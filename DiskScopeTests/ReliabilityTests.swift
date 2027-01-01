import XCTest
/// Cases where an earlier result, a second link or a hidden part of a file could mislead a decision to remove something.
final class ReliabilityTests:XCTestCase{
    @MainActor private func wait(_ what:String,_ done:()->Bool)async throws{
        let end=Date(timeIntervalSinceNow:15)
        while !done(){
            guard Date()<end else{XCTFail("Timed out: "+what);throw ScanFailure.cancelled}
            try await Task.sleep(for:.milliseconds(15))
        }
    }
    @MainActor private func open(_ f:Fixture)async throws->Workspace{
        let m=Workspace(isolated:true);m.scan(f.dir.path)
        try await wait("scan"){m.busy==nil && m.verification == .verified}
        m.events=nil // Only explicit scans below should run.
        return m
    }
    @MainActor private func review(_ m:Workspace,_ path:String)async throws->Bool{
        m.trashPlan=nil;m.notice=nil;m.mirror([path]);XCTAssertEqual(m.selectionPath,path);m.trash()
        try await wait("review"){m.trashPlan != nil || m.notice != nil}
        return m.trashPlan != nil
    }
    private func grow(_ url:URL,_ size:Int)throws{
        let h=try FileHandle(forWritingTo:url);try h.truncate(atOffset:0);try h.write(contentsOf:Data(repeating:7,count:size));try h.close()
    }
    @MainActor func testOutdatedDuplicatesCannotBeRemoved()async throws{
        let f=try Fixture(),data=Data(repeating:1,count:20_000)
        for name in ["a/cv","b/cv","c/cv"]{try f.write(name,data)}
        let m=try await open(f);defer{m.shutdown()}
        m.analysis.duplicateMinimumKB=1;m.analyzeDuplicates();try await wait("duplicates"){m.analysis.running==nil};m.switchPanel(.duplicates)
        let fresh=try await review(m,f.url("a/cv").path);XCTAssertTrue(fresh)
        // Changed while the review is open.
        let plan=try XCTUnwrap(m.trashPlan)
        try f.write("b/cv",Data(count:5));try f.write("c/cv",Data(count:6))
        XCTAssertEqual(plan.executeAfterConfirmation(running:[]){_ in XCTFail("Moved without a remaining copy")}.moved,[])
        func rescan()async throws{let v=m.tree.version;m.rescan();try await wait("rescan"){m.busy==nil && m.tree.version != v};m.events=nil}
        try await rescan()
        let lastCopy=try await review(m,f.url("a/cv").path);XCTAssertFalse(lastCopy,"No other copy is left")
        let replaced=try await review(m,f.url("b/cv").path);XCTAssertFalse(replaced,"The file is a different one now")
        // The same file chosen elsewhere can be removed, with a warning.
        m.switchPanel(.columns)
        let elsewhere=try await review(m,f.url("b/cv").path);XCTAssertTrue(elsewhere)
        XCTAssertTrue(m.trashPlan?.targets[0].risks.contains{$0.contains(L("Files changed since the duplicate analysis. Do not rely on that result.","重复文件分析后，文件有变化，请勿依据该结果。"))} ?? false)
    }
    @MainActor func testRemovingOneCopyKeepsTheOthersUsable()async throws{
        let f=try Fixture(),data=Data(repeating:1,count:20_000)
        for name in ["a/cv","b/cv","c/cv"]{try f.write(name,data)}
        let m=try await open(f);defer{m.shutdown()}
        m.analysis.duplicateMinimumKB=1;m.analyzeDuplicates();try await wait("duplicates"){m.analysis.running==nil};m.switchPanel(.duplicates)
        try f.fm.removeItem(at:f.url("a/cv"));let v=m.tree.version;m.rescan();try await wait("rescan"){m.busy==nil && m.tree.version != v}
        let second=try await review(m,f.url("b/cv").path);XCTAssertTrue(second)
    }
    func testReplacedLeftoverIsRefused()throws{
        let f=try Fixture();try f.write("Library/Caches/com.gone.app/x")
        let old=try f.scan(),row=LeftoverRow(old,try XCTUnwrap(OrphanAnalyzer().analyze(old,AppAnalysis()).first))
        XCTAssertTrue(RemovalNotes.claims([row.path],leftovers:[row]).allSatisfy(\.holds))
        try f.write("Library/Caches/com.gone.app/y");XCTAssertTrue(row.seen.unchanged,"New contents do not make it another folder")
        try f.fm.moveItem(atPath:row.path,toPath:f.url("kept").path);try f.write("Library/Caches/com.gone.app/x")
        let t=try f.scan(),id=try XCTUnwrap(t.lookup(row.path))
        XCTAssertThrowsError(try TrashPlan.prepare(t,[id],claims:RemovalNotes.claims([row.path],leftovers:[row])))
    }
    func testResourceForksAreCompared()throws{
        let f=try Fixture(),name="com.apple.ResourceFork"
        func set(_ path:String,_ attribute:String,_ bytes:[UInt8])throws{guard setxattr(f.url(path).path,attribute,bytes,bytes.count,0,0)==0 else{throw XCTSkip("No extended attributes here")}}
        for size in [9000,40_000]{for n in 0..<5{try f.write("s\(size)/f\(n)",Data(repeating:1,count:size))}
            try set("s\(size)/f0",name,Array(repeating:1,count:3000));try set("s\(size)/f1",name,Array(repeating:2,count:3000));try set("s\(size)/f2",name,Array(repeating:1,count:3000))
            // Other attributes, such as a Finder tag, do not make a copy different.
            try set("s\(size)/f3","com.example.note",[1,2,3])
        }
        let t=try f.scan(),groups=try DuplicateAnalyzer().find(t).groups
        XCTAssertEqual(Set(groups.map{Set($0.members.map{t.nodes[$0].name})}),[["f0","f2"],["f3","f4"]]);XCTAssertEqual(groups.count,4)
        // The fork is part of the listed size. That alone must not look like a change.
        let rows=DuplicateResults(t,DuplicateResult(groups:groups),folder:"").rows
        XCTAssertTrue(rows.allSatisfy{Claim(chosen:$0.members.map(\.seen)).holds})
        XCTAssertTrue(groups.allSatisfy{$0.digest?.count==64});XCTAssertEqual(Set(groups.filter{$0.bytes==9000}.map(\.digest)).count,1,"The checksum covers the data only")
    }
    /// macOS stores compressed content in a resource fork and hides it. It must not count as a difference.
    func testCompressionIsNotAResourceFork()throws{
        let source="/System/Library/Fonts/ZapfDingbats.ttf"
        guard ds_info(source).flags & 0x20 != 0 else{throw XCTSkip("No compressed system file")}
        XCTAssertEqual(try LocalReader(path:source).forkSize(),0)
    }
    func testLinkedFilesMoveTogether()throws{
        for (change,fork) in [(false,false),(true,false),(false,true)]{
            let f=try Fixture(),first=try f.write("one",Data(count:9000))
            if fork{_=setxattr(first.path,"com.apple.ResourceFork",Array(repeating:UInt8(1),count:3000),3000,0,0)}
            try f.folder("box");try f.folder("bin")
            try f.fm.linkItem(at:first,to:f.url("two"));try f.fm.linkItem(at:first,to:f.url("box/three"))
            let t=try f.scan(),plan=try TrashPlan.prepare(t,[try f.id("one",t),try f.id("two",t),try f.id("box",t)])
            var n=0
            let outcome=plan.executeAfterConfirmation(running:[]){url in
                n+=1;let to=f.url("bin/\(n)");try f.fm.moveItem(at:url,to:to)
                if change && n==1{try self.grow(f.fm.fileExists(atPath:f.url("box/three").path) ? f.url("box/three"):f.url("one"),50)}
            }
            XCTAssertEqual(outcome.moved.count,change ? 1:3,outcome.failed.joined(separator:"\n"))
        }
    }
    func testEveryLinkShowsTheNewSize()throws{
        let f=try Fixture(),first=try f.write("a/x",Data(count:4096));try f.folder("b/deep");try f.fm.linkItem(at:first,to:f.url("b/deep/y"));try f.write("c/other")
        func update(_ old:Tree,_ path:String)throws->Tree{var c=Changes();c.add(f.url(path).path,0);return try Scanner().scan(f.dir.path,reuse:old,dirty:c.paths)}
        func state(_ t:Tree)->[String]{t.nodes.indices.map{"\(t.path($0))|\(t.nodes[$0].logical)|\(t.nodes[$0].allocated)|\(t.nodes[$0].possible)|\(t.nodes[$0].info.folder ? 0:t.nodes[$0].info.links)"}.sorted()}
        let cache=Cache(folder:f.url("../"+f.dir.lastPathComponent+"-index"));defer{try? f.fm.removeItem(at:cache.folder)}
        var t=try f.scan();try cache.update(t,Control())
        try grow(f.url("a/x"),65_536);t=try update(t,"a/x");XCTAssertEqual(t.nodes[try f.id("b/deep/y",t)].logical,65_536);XCTAssertEqual(state(t),state(try f.scan()))
        try cache.update(t,Control());XCTAssertEqual(state(try XCTUnwrap(cache.connect().load())),state(t),"The index keeps the new size too")
        try f.fm.removeItem(at:f.url("a/x"));t=try update(t,"a/x");XCTAssertEqual(t.nodes[try f.id("b/deep/y",t)].info.links,1);XCTAssertEqual(state(t),state(try f.scan()))
        try f.fm.linkItem(at:f.url("b/deep/y"),to:f.url("c/z"));t=try update(t,"c/z");XCTAssertEqual(t.nodes[try f.id("b/deep/y",t)].info.links,2);XCTAssertEqual(state(t),state(try f.scan()))
    }
    @MainActor func testFolderRescanReadsEverythingInside()async throws{
        let f=try Fixture();try f.write("app/vm/deep/img",Data(count:4096));try f.write("other/sub/gone")
        let m=Workspace(isolated:true);defer{m.shutdown()};m.scan(f.dir.path);try await wait("scan"){m.busy==nil && m.verification == .verified}
        // Updates are off, but the result still counts as watched.
        m.live=false;let first=m.tree
        try grow(f.url("app/vm/deep/img"),65_536);m.select([try f.id("app",m.tree)]);XCTAssertNotNil(m.events)
        m.rescan(true);try await wait("folder"){m.busy==nil && m.tree.version != first.version}
        XCTAssertEqual(m.tree.nodes[try f.id("app/vm/deep/img",m.tree)].logical,65_536);XCTAssertEqual(m.verification,.verified)
    }
    @MainActor func testFolderRescanDoesNotVerifyAnEarlierSession()async throws{
        let f=try Fixture();try f.write("app/file");try f.write("other/sub/gone")
        let old=try f.scan(),m=Workspace(isolated:true);defer{m.shutdown()}
        try f.fm.removeItem(at:f.url("other/sub/gone"));try f.write("other/sub/new")
        try await Task.sleep(for:.seconds(2)) // Until these changes are no longer reported as new.
        m.scanRoot=f.dir.path;m.publish(old,state:.cached);XCTAssertTrue(m.cachedOnly)
        m.select([try f.id("app",m.tree)]);m.rescan(true);try await wait("rescan"){m.busy==nil && m.tree.version != old.version}
        XCTAssertNil(m.tree.lookup(f.url("other/sub/gone").path));XCTAssertNotNil(m.tree.lookup(f.url("other/sub/new").path));XCTAssertEqual(m.verification,.verified)
    }
    func testBroadPreferencePathKeepsTheCache()throws{
        let f=try Fixture();try f.app("Video","org.demo.video");try f.write("Library/Caches/org.demo.video/c",Data(count:3_000_000));try f.write("Projects/movie",Data(count:500_000))
        for (path,expected) in [("none",1),("Library",1),("",1),("Projects",2)]{
            try f.plist("Library/Preferences/org.demo.video.plist",["folder":path.isEmpty ? f.dir.path:f.url(path).path])
            let app=try XCTUnwrap(ApplicationAnalyzer().analyze(f.scan()).apps.first)
            XCTAssertGreaterThanOrEqual(app.breakdown[.cache] ?? 0,3_000_000,path);XCTAssertGreaterThan(app.total,3_000_000,path)
            // A specific folder is still listed as a possible part.
            XCTAssertEqual(app.roots.filter{$0.role == .cache || $0.confidence == .possible}.count,expected,path)
        }
    }
    func testPersonalDataInsideCaches()throws{
        let f=try Fixture()
        func cache(_ name:String,_ files:[String])throws{for file in files{try f.write("Library/Caches/"+name+"/"+file,Data(count:9000))}}
        try cache("com.gone.browser",["img","State/Profiles/Bookmarks"])
        try cache("com.gone.reader",["Cache.db","fsCachedData/1","web/Default/Cache/data_1","web/Profiles/x/cache2/e"])
        try cache("com.gone.chat",["v/databases/chat.sqlite"])
        let t=try f.scan(),found=try OrphanAnalyzer().analyze(t,AppAnalysis())
        XCTAssertEqual(Dictionary(uniqueKeysWithValues:found.map{($0.owner,$0.regenerable)}),["com.gone.browser":false,"com.gone.reader":true,"com.gone.chat":false])
        let risky=FileExplainer.explain(t,try f.id("Library/Caches/com.gone.browser",t)),plain=FileExplainer.explain(t,try f.id("Library/Caches/com.gone.reader",t))
        XCTAssertNil(risky.regenerable);XCTAssertEqual(risky.advice,.review);XCTAssertEqual(plain.regenerable,true);XCTAssertEqual(plain.advice,.rebuildable)
    }
    func testCleanableLeavesOutUserData()throws{
        let f=try Fixture(),base="Library/Caches/org.demo.chat/";try f.app("Chat","org.demo.chat")
        try f.write(base+"img",Data(count:8_000_000));try f.write(base+"databases/chat.sqlite",Data(count:5_000_000));try f.write(base+"Cache.db",Data(count:100_000))
        let inside=try f.write(base+"l1",Data(count:700_000));try f.fm.linkItem(at:inside,to:f.url(base+"l2"))
        let shared=try f.write(base+"s1",Data(count:900_000));try f.fm.linkItem(at:shared,to:f.url("elsewhere"))
        let t=try f.scan(),app=try XCTUnwrap(ApplicationAnalyzer().analyze(t).apps.first)
        func size(_ p:String)throws->Int64{t.nodes[try f.id(base+p,t)].allocated}
        XCTAssertEqual(app.cleanable,try size("img")+size("Cache.db")+size("l1"));XCTAssertEqual(app.breakdown[.user],try size("databases/chat.sqlite"))
    }
}
