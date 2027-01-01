import XCTest
/// The data volume is reached through two names, /System/Volumes/Data/private and /private.
/// A scan of either one must give the same protection, updates and results.
final class DataVolumeTests:XCTestCase{
    private func roots(_ f:Fixture)throws->[String]{
        let long="/System/Volumes/Data"+f.dir.path
        guard ds_info(long).ino==ds_info(f.dir.path).ino else{throw XCTSkip("No separate data volume on this system")}
        return [f.dir.path,long]
    }
    func testRunningAppsAndOwnDataStayProtected()throws{
        let f=try Fixture(),names=try roots(f)
        try f.app("Run","org.demo.run");try f.write("store/current.sqlite");try f.write("other/file")
        for root in names{
            let t=try Scanner().scan(root)
            func plan(_ item:String,_ named:String)throws->TrashPlan{
                try TrashPlan.prepare(t,[try XCTUnwrap(t.lookup(root+"/"+item))],running:[named+"/Applications/Run.app"],privateDirectory:named+"/store")
            }
            for named in names{
                for item in ["Applications/Run.app","Applications","Applications/Run.app/Contents/Info.plist","store","store/current.sqlite"]{
                    XCTAssertThrowsError(try plan(item,named),"\(item) scanned as \(root), known as \(named)")
                }
                XCTAssertEqual(try plan("other",named).targets.map(\.path),[root+"/other"])
            }
        }
    }
    func testAnalysesAgree()throws{
        let f=try Fixture(),names=try roots(f)
        try f.app("Run","org.demo.run");try f.write("Library/Caches/org.demo.run/data",Data(count:50_000))
        let program="Applications/Run.app/Contents/MacOS/Run",library="lib/libshared.dylib"
        try f.plist("Library/LaunchAgents/org.demo.helper.plist",["Label":"helper","Program":f.url(program).path])
        try f.write(library,MachOFixture.image(type:6))
        try f.write(program,MachOFixture.image(type:2,loads:[(MachOFixture.load,f.url(library).path),(MachOFixture.load,"@executable_path/../../../../lib/libshared.dylib")]))
        for root in names{
            let t=try Scanner().scan(root)
            let known=InstalledApps(entries:[InstalledApps.Entry(path:f.url("Applications/Run.app").path,name:"Run",bundleID:"org.demo.run")])
            let apps=try ApplicationAnalyzer().analyze(t,installed:known)
            XCTAssertEqual(apps.apps.count,1,root);XCTAssertTrue(apps.shared.isEmpty,root)
            XCTAssertEqual(apps.apps.first?.roots.contains{$0.role == .launch},true,root)
            let graph=try DependencyAnalyzer().index(t),id=try XCTUnwrap(t.lookup(root+"/"+library))
            let report=DependencyAnalyzer.inspect(t,id,graph:graph)
            XCTAssertEqual(Set(report.usedBy.map(\.source)),[root+"/"+program],root);XCTAssertEqual(report.usedBy.count,2,root)
            XCTAssertEqual(RemovalNotes.collect(t,[id],apps:nil,duplicates:nil,graph:graph).notes[id]?.count,1,root)
            // Results can name a file either way.
            XCTAssertEqual(t.lookup(f.url(library).path),id,root)
        }
    }
    func testOwnIndexIsLeftOut()throws{
        let f=try Fixture();try f.write("store/current.sqlite");try f.write("other/file")
        for root in try roots(f){
            let t=try Scanner(skip:f.url("store").path).scan(root),id=try XCTUnwrap(t.lookup(root+"/store"))
            XCTAssertTrue(t.nodes[id].excluded,root)
        }
    }
    @MainActor func testChangesAreNotedUnderBothNames()async throws{
        let f=try Fixture();try f.write("a")
        for (n,root) in try roots(f).enumerated(){
            let m=Workspace(isolated:true);defer{m.shutdown()}
            m.scan(root)
            for _ in 0..<500 where m.busy != nil || m.verification != .verified{try await Task.sleep(for:.milliseconds(20))}
            XCTAssertEqual(m.verification,.verified)
            try f.write("new\(n)")
            // The first round can still be told about the files written before it, so it may take more than one update.
            for _ in 0..<400 where m.tree.lookup(root+"/new\(n)")==nil{if m.changed{m.update()};try await Task.sleep(for:.milliseconds(20))}
            XCTAssertNotNil(m.tree.lookup(root+"/new\(n)"),"No change noted for "+root)
        }
    }
}
