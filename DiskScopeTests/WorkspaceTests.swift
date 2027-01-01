import AppKit
import XCTest
/// Drives the window model and the drawn views without showing a window.
@MainActor final class WorkspaceTests:XCTestCase{
    private func wait(_ what:String,_ seconds:Double=15,_ done:()->Bool)async throws{
        let end=Date(timeIntervalSinceNow:seconds)
        while !done(){
            guard Date()<end else{XCTFail("Timed out: "+what);throw ScanFailure.cancelled}
            try await Task.sleep(for:.milliseconds(15))
        }
    }
    private func open(_ f:Fixture,_ sub:String?=nil)async throws->Workspace{
        let m=Workspace(isolated:true)
        m.scan(sub.map{f.url($0).path} ?? f.dir.path)
        try await wait("scan"){m.busy==nil && (m.verification == .verified || m.verification == .incomplete)}
        return m
    }
    private func id(_ m:Workspace,_ f:Fixture,_ name:String)throws->Int{try XCTUnwrap(m.tree.lookup(f.url(name).path))}
    func testNothingIsReadBeforeAChoice()async throws{
        let m=Workspace(isolated:true)
        m.launch();try await Task.sleep(for:.milliseconds(100))
        XCTAssertNil(m.access.root);XCTAssertNil(m.events);XCTAssertFalse(m.loaded);XCTAssertEqual(m.verification,.none);XCTAssertFalse(m.canAnalyze)
        XCTAssertTrue(m.extraLocations.isEmpty)
    }
    func testFourViewsShareOneSelection()async throws{
        let f=try Fixture()
        try f.app("Demo","org.demo.app");try f.write("Applications/Demo.app/Contents/MacOS/Demo",Data(count:300_000))
        try f.write("Library/Caches/org.demo.app/data",Data(count:200_000));try f.write("Library/Caches/org.demo.app/more",Data(count:90_000))
        let m=try await open(f)
        defer{m.shutdown()}
        let cache=try id(m,f,"Library/Caches/org.demo.app"),file=try id(m,f,"Library/Caches/org.demo.app/data")
        m.select([cache]);XCTAssertEqual(m.directory,cache)
        m.switchPanel(.treemap);XCTAssertEqual(m.canvas,cache)
        m.select([file]);XCTAssertEqual(m.canvas,cache,"Highlighting an item must not leave the drawn folder")
        m.switchPanel(.sunburst);XCTAssertEqual(m.canvas,cache);XCTAssertEqual(m.selected,[file])
        m.leaveCanvas();XCTAssertEqual(m.tree.path(m.canvas),f.url("Library/Caches").path);XCTAssertEqual(m.selected,[m.canvas])
        m.go(-1);XCTAssertEqual(m.panel,.sunburst);XCTAssertEqual(m.selected,[file])
        m.analyzeApplications(leftovers:true)
        try await wait("analysis"){m.analysis.running==nil}
        m.switchPanel(.applications)
        let app=try XCTUnwrap(m.analysis.applications?.apps.first),piece=try XCTUnwrap(app.pieces.first{$0.role == .cache})
        m.mirror([piece.path]);XCTAssertEqual(m.selected,[cache])
        m.locate(path:piece.path);XCTAssertEqual(m.panel,.columns);XCTAssertEqual(m.selected,[cache]);XCTAssertEqual(m.directions.last,cache)
        XCTAssertEqual(m.analysis.leftovers,[])
        m.switchPanel(.treemap);XCTAssertEqual(m.canvas,cache)
    }
    func testCanvasDrawingAndClicks()async throws{
        let f=try Fixture()
        try f.write("folder/inner",Data(count:600_000));try f.write("file",Data(count:300_000))
        let m=try await open(f);defer{m.shutdown()}
        for style in [MapCanvas.Style.treemap,.sunburst]{
            m.switchPanel(style == .treemap ? .treemap:.sunburst);m.select([0])
            let view=MapCanvas(frame:NSRect(x:0,y:0,width:700,height:500))
            view.render(m,style:style)
            try await wait("layout"){!view.shapes.isEmpty}
            let image=try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in:view.bounds));view.cacheDisplay(in:view.bounds,to:image)
            var colours=Set<String>()
            for x in stride(from:5,to:image.pixelsWide,by:40){for y in stride(from:5,to:image.pixelsHigh,by:40){colours.insert(image.colorAt(x:x,y:y)?.description ?? "")}}
            XCTAssertGreaterThan(colours.count,2)
            XCTAssertEqual(view.accessibilityChildren()?.count,2)
            let file=try id(m,f,"file"),folder=try id(m,f,"folder")
            view.pick(try XCTUnwrap(view.shapes.firstIndex{$0.id==file}));XCTAssertEqual(m.selected,[file]);XCTAssertEqual(m.canvas,0)
            view.pick(try XCTUnwrap(view.shapes.firstIndex{$0.id==folder}),extend:true);XCTAssertEqual(Set(m.selected),[file,folder]);XCTAssertEqual(m.canvas,0)
            view.pick(try XCTUnwrap(view.shapes.firstIndex{$0.id==folder}));XCTAssertEqual(m.canvas,folder)
            view.render(m,style:style);try await wait("inner layout"){view.shapes.first?.folder==folder}
            m.leaveCanvas();XCTAssertEqual(m.canvas,0)
        }
    }
    func testRescanKeepsSelectionAndMarksAnalysesOutdated()async throws{
        let f=try Fixture(),data=Data(repeating:7,count:20_000)
        try f.write("a/x",data);try f.write("b/y",data);try f.write("c/z",Data(count:5))
        let m=try await open(f);defer{m.shutdown()}
        m.events=nil // Only the explicit scan below should run.
        m.analysis.duplicateMinimumKB=1;m.analyzeDuplicates()
        try await wait("duplicates"){m.analysis.running==nil}
        let row=try XCTUnwrap(m.analysis.duplicates?.rows.first);XCTAssertEqual(row.copies,2);XCTAssertFalse(m.outdated(.duplicates))
        m.select([try id(m,f,"c")]);let before=m.tree.version
        try f.write("0/new");try f.fm.removeItem(at:f.url("a"))
        m.rescan();try await wait("rescan"){m.busy==nil && m.tree.version != before}
        XCTAssertEqual(m.selectionPath,f.url("c").path);XCTAssertTrue(m.outdated(.duplicates))
        m.choose(path:f.url("a/x").path);XCTAssertNotNil(m.notice);XCTAssertEqual(m.selectionPath,f.url("c").path,"A missing path must not select another file")
        m.choose(path:f.url("b/y").path);XCTAssertEqual(m.selectionPath,f.url("b/y").path)
        m.scan(f.url("b").path);XCTAssertNil(m.analysis.duplicates)
    }
    func testDeniedRootIsNotRetried()async throws{
        let f=try Fixture();try f.write("closed/x")
        let path=f.url("closed").path
        guard chmod(path,0)==0 else{throw XCTSkip("Cannot restrict synthetic fixture")}
        defer{_ = chmod(path,0o700)}
        let m=Workspace(isolated:true);defer{m.shutdown()}
        m.scan(path);try await wait("refusal"){m.busy==nil && m.verification == .denied}
        XCTAssertNil(m.events);XCTAssertFalse(m.canAnalyze);XCTAssertFalse(m.canTrash);XCTAssertNil(m.notice)
        var c=Changes();c.add(path+"/x",0);m.changes(c,path);XCTAssertFalse(m.changed);m.update();XCTAssertNil(m.busy)
        chmod(path,0o700);m.rescan();try await wait("retry"){m.busy==nil && m.verification == .verified};XCTAssertEqual(m.tree.files,1)
    }
    func testChangesAreOnlyReadOnRequest()async throws{
        let f=try Fixture();try f.write("a");try f.write("sub/b")
        let m=try await open(f);defer{m.shutdown()}
        let first=m.tree.version
        XCTAssertFalse(m.changed,"What was there before the scan is not a change")
        try f.write("sub/later");try await wait("note"){m.changed}
        try await Task.sleep(for:.seconds(3))
        XCTAssertEqual(m.tree.version,first,"Nothing is scanned without a request");XCTAssertNil(m.busy);XCTAssertNil(m.tree.lookup(f.url("sub/later").path))
        m.update();try await wait("update"){m.busy==nil && m.tree.version != first}
        XCTAssertNotNil(m.tree.lookup(f.url("sub/later").path));XCTAssertEqual(m.verification,.verified)
        try await Task.sleep(for:.seconds(3));XCTAssertFalse(m.changed,"Changes that were read are not reported again")
        m.shutdown();XCTAssertNil(m.events);XCTAssertNil(m.access.root)
    }
    func testSearchFilterAndSort()async throws{
        let f=try Fixture()
        try f.write("one.txt",Data(count:5000));try f.write("sub/two.txt",Data(count:90_000));try f.write("sub/three.dat",Data(count:9))
        let m=try await open(f);defer{m.shutdown()}
        m.query="t";m.filter();try await wait("search"){!m.filtering}
        m.typeFilter="txt";m.filter();try await wait("type"){!m.filtering}
        XCTAssertEqual(m.resultIDs.map{m.tree.nodes[$0].name},["two.txt","one.txt"])
        m.listing.order = .smallest;m.filter();try await wait("order"){!m.filtering}
        XCTAssertEqual(m.resultIDs.map{m.tree.nodes[$0].name},["one.txt","two.txt"])
        m.escape();XCTAssertFalse(m.resultsMode)
    }
    func testLargeSearchUsesEveryPartOnce()async throws{
        // Built in memory: enough items to split the search into several parts.
        var t=Tree(root:"/private/tmp/none"),folder=DSInfo(),file=DSInfo()
        folder.mode=UInt16(S_IFDIR);file.mode=UInt16(S_IFREG)
        _=t.add(Item(name:"none",info:folder,parent:-1))
        for k in 1...130_000{_=t.add(Item(name:k%1000==0 ? "Needle \(k)":k%1000==1 ? ".needle \(k)":"item \(k)",info:file,parent:0))}
        t.aggregate()
        let m=Workspace(isolated:true);defer{m.shutdown()}
        m.publish(t,state:.cached);m.listing.hidden=false
        m.query="needle";m.filter();try await wait("search"){!m.filtering}
        XCTAssertEqual(m.resultIDs.count,130);XCTAssertEqual(Set(m.resultIDs).count,130);XCTAssertTrue(m.resultIDs.allSatisfy{m.tree.nodes[$0].name.hasPrefix("Needle")})
        m.listing.hidden=true;m.filter();try await wait("hidden"){!m.filtering};XCTAssertEqual(m.resultIDs.count,260)
    }
    func testIncompleteStateSaysWhy()async throws{
        let f=try Fixture();try f.write("a/locked/x");try f.write("b/locked/y");try f.write("c/fine",Data(count:900))
        let paths=[f.url("a/locked").path,f.url("b/locked").path]
        for p in paths{guard chmod(p,0)==0 else{throw XCTSkip("Cannot restrict synthetic fixture")}}
        defer{for p in paths{_ = chmod(p,0o700)}}
        let m=try await open(f);defer{m.shutdown()}
        XCTAssertEqual(m.verification,.incomplete)
        XCTAssertEqual(m.incompleteReason,"2 "+L("without permission","处无权限"))
        XCTAssertEqual(m.tree.deniedCount(in:0),2);XCTAssertEqual(m.tree.deniedCount(in:try id(m,f,"a")),1);XCTAssertEqual(m.tree.deniedCount(in:try id(m,f,"c")),0)
        m.switchPanel(.issues);try await wait("issues"){!m.filtering};XCTAssertEqual(m.resultIDs.count,2)
        // An automatic update remembers the refusals and keeps the same explanation.
        var c=Changes();c.add(f.url("c").path,0);let before=m.tree.version
        m.scan(m.scanRoot,keep:true,changes:c);try await wait("update"){m.busy==nil && m.tree.version != before}
        XCTAssertEqual(m.incompleteReason,"2 "+L("without permission","处无权限"))
        for p in paths{_ = chmod(p,0o700)}
        m.rescan();try await wait("rescan"){m.busy==nil && m.verification == .verified}
        XCTAssertNil(m.incompleteReason)
        // Stopping a rescan leaves the earlier result as it was.
        m.rescan();m.stop();XCTAssertEqual(m.verification,.verified);XCTAssertNil(m.incompleteReason);XCTAssertNotNil(m.events)
        // A first scan that is stopped has no complete result to show.
        m.scan(f.url("a").path);m.stop();XCTAssertEqual(m.verification,.incomplete);XCTAssertFalse(m.scanned);XCTAssertNil(m.events)
    }
    func testNameQueryAgreesWithSystemSearch(){
        let names=["Readme.txt","README","résumé.pdf","日本語 Readme","a","","İstanbul","file K.txt","reREADme"]
        for q in ["readme","ReadMe","a","é","日本","E.T","me","k","zz"]{
            for n in names{XCTAssertEqual(NameQuery(q).matches(n),n.localizedCaseInsensitiveContains(q),"\(q) in \(n)")}
        }
    }
    func testFileMenuAndTrashReview()async throws{
        let f=try Fixture();try f.write("Notes/Readme.txt",Data(count:500))
        let m=try await open(f);defer{m.shutdown()}
        let file=try id(m,f,"Notes/Readme.txt");m.select([file])
        let titles=m.fileMenu().items.map(\.title)
        for name in [L("Open","打开"),L("Open With","打开方式"),L("Quick Look","快速查看"),L("Reveal in Finder","在访达中显示"),L("Copy","复制"),L("Copy Path","复制路径"),L("Get Info","显示简介"),L("Explain This File","解释此文件"),L("Analyze Dependencies","分析依赖关系"),L("Find Duplicates","查找重复文件"),L("Rescan","重新扫描"),L("Move to Trash…","移至废纸篓…")]{
            XCTAssertTrue(titles.contains(name),name)
        }
        m.trash();try await wait("review"){m.trashPlan != nil || m.notice != nil}
        XCTAssertEqual(m.trashPlan?.targets.map(\.path),[f.url("Notes/Readme.txt").path],m.notice?.message ?? "")
        m.trashPlan=nil // Cancel
        XCTAssertTrue(f.fm.fileExists(atPath:f.url("Notes/Readme.txt").path));XCTAssertNil(m.busy)
    }
    func testRemovalWarnings()async throws{
        let f=try Fixture(),data=Data(repeating:9,count:30_000)
        try f.write("keep/copy1",data);try f.write("gone/copy2",data)
        try f.write("gone/libx.dylib",MachOFixture.image(type:6));try f.write("bin/tool",MachOFixture.image(type:2,loads:[(MachOFixture.load,f.url("gone/libx.dylib").path)]))
        let t=try f.scan(),copies=DuplicateResults(t,try DuplicateAnalyzer(minimum:1000).find(t),folder:""),graph=try DependencyAnalyzer().index(t)
        let gone=try f.id("gone",t),one=RemovalNotes.collect(t,[gone],apps:nil,duplicates:copies,graph:graph)
        XCTAssertEqual(one.notes[gone]?.count,1);XCTAssertTrue(one.notes[gone]?[0].contains("bin/tool") ?? false)
        let all=RemovalNotes.collect(t,[gone,try f.id("keep",t)],apps:nil,duplicates:copies,graph:graph)
        XCTAssertTrue(all.notes.values.joined().contains{$0.contains(L("Every copy of this content is selected. None would remain.","已选中此内容的全部副本，不会保留任何一份。"))})
        let plan=try TrashPlan.prepare(t,[gone],shared:one.shared,notes:one.notes)
        XCTAssertTrue(plan.targets[0].risks.contains{$0.contains("bin/tool")})
    }
}
