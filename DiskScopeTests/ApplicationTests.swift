import XCTest
extension Fixture {
    func app(_ name:String,_ identifier:String,path:String="Applications")throws{
        try plist(path+"/"+name+".app/Contents/Info.plist",["CFBundleIdentifier":identifier,"CFBundleDisplayName":name,"CFBundleShortVersionString":"1.2.3","CFBundleExecutable":name])
    }
}
final class ApplicationTests:XCTestCase{
    func testSteam()throws{
        let f=try Fixture()
        try f.app("Steam","com.valvesoftware.steam")
        try f.write("Applications/Steam.app/Contents/MacOS/Steam",Data(repeating:1,count:11_000_000))
        try f.write("Library/Application Support/Steam/steamapps/content",Data(repeating:5,count:12_000_000))
        try f.write("Library/Caches/com.valvesoftware.steam/local",Data(repeating:2,count:32000))
        try f.write("Library/Application Support/Steam copies/ignored")
        let t=try f.scan()
        let analysis=try ApplicationAnalyzer().analyze(t)
        let app=try XCTUnwrap(analysis.apps.first)
        XCTAssertEqual(app.roots.count,3)
        XCTAssertGreaterThan(app.total,23_000_000)
        XCTAssertGreaterThan(app.cleanable,0)
        XCTAssertGreaterThan(app.breakdown[.resources,default:0],11_000_000)
        XCTAssertEqual(analysis.global,app.total)
        XCTAssertTrue(analysis.matches(t,try f.id("Library/Application Support/Steam copies",t)).isEmpty)
    }
    func testArcDiaAndMissingReferences()throws{
        let f=try Fixture()
        try f.write("Library/Caches/company.thebrowser.Browser/a")
        try f.write("Library/Application Support/Arc/Profiles/bookmarks")
        try f.write("Library/Application Support/Dia/Default/data.db")
        try f.plist("Library/LaunchAgents/local.abandoned.plist",["Program":f.url("gone").path,"Label":"local.abandoned"])
        try f.fm.createSymbolicLink(atPath:f.url("link").path,withDestinationPath:"gone")
        try f.app("Custom","local.my.actual",path:"Software")
        try f.write("Library/Caches/local.my.actual/kept")
        let tree=try f.scan(),analysis=try ApplicationAnalyzer().analyze(tree)
        let items=try OrphanAnalyzer().analyze(tree,analysis)
        XCTAssertEqual(items.count,5)
        XCTAssertEqual(items.filter(\.regenerable).count,1)
        XCTAssertFalse(items.contains{$0.owner=="Custom"})
        XCTAssertTrue(items.contains{$0.owner=="Arc" && !$0.regenerable})
        XCTAssertTrue(items.contains{$0.owner=="Dia" && !$0.regenerable})
        XCTAssertTrue(items.contains{$0.confidence == .confirmed && tree.nodes[$0.id].info.link})
    }
    func testMigrationAndConfiguration()throws{
        let f=try Fixture()
        let bid="com.ggnetwork.desktop.launcher.live.ggpcom"
        let old="Library/Application Support/com.nsuslab.ncf.launcher.live.ggpcom"
        let newer="Library/Containers/"+bid+"/Data/"+old
        try f.app("GGPoker",bid)
        try f.write(old+"/assets/a");try f.write(newer+"/assets/b")
        try f.plist(old+"/config.plist",["resources":f.url(newer).path])
        let tree=try f.scan()
        let apps=try ApplicationAnalyzer().analyze(tree)
        let items=try OrphanAnalyzer().analyze(tree,apps)
        let match=try XCTUnwrap(items.first(where:{$0.owner=="GGPoker"}))
        XCTAssertEqual(match.confidence,.probable)
        XCTAssertGreaterThanOrEqual(match.evidence.count,4)
        XCTAssertFalse(match.regenerable)
    }
    func testMultipleVersionsSharedData()throws{
        let f=try Fixture()
        try f.app("Editor","org.demo.editor");try f.app("Editor 2","org.demo.editor",path:"Custom")
        try f.write("Library/Containers/org.demo.editor/Data/Shared")
        try f.plist("Library/Containers/org.demo.editor/.com.apple.containermanagerd.metadata.plist",["MCMMetadataIdentifier":"org.demo.editor"])
        let tree=try f.scan(),analysis=try ApplicationAnalyzer().analyze(tree)
        XCTAssertEqual(analysis.apps.count,2);XCTAssertEqual(analysis.shared.count,1)
        XCTAssertEqual(analysis.global,tree.nodes[0].allocated)
        XCTAssertGreaterThan(analysis.apps.map(\.total).reduce(0,+),analysis.global)
        XCTAssertTrue(analysis.apps.allSatisfy{$0.roots.last?.confidence == .confirmed})
    }
    func testInstalledAppsOutsideScanAreNotLeftovers()throws{
        let f=try Fixture()
        for name in ["org.demo.notes","org.demo.notes.share-extension","com.apple.something","org.vendor.gone","net.elsewhere.tool"]{try f.write("home/Library/Containers/"+name+"/Data/x")}
        try f.write("home/Library/Group Containers/ABCDE12345.shared.data/x")
        try f.write("home/Library/Caches/org.demo.notes/c",Data(count:9000))
        let t=try Scanner().scan(f.url("home").path)
        let notes=InstalledApps.Entry(path:"/Applications/Notes Demo.app",name:"Notes Demo",bundleID:"org.demo.notes",team:"ABCDE12345")
        let installed=InstalledApps(entries:[notes],registered:{$0=="net.elsewhere.tool"})
        let apps=try ApplicationAnalyzer().analyze(t,installed:installed)
        let app=try XCTUnwrap(apps.apps.first)
        XCTAssertEqual(apps.apps.count,1);XCTAssertEqual(app.outside,notes.path);XCTAssertGreaterThan(app.cleanable,0)
        let found=try OrphanAnalyzer().analyze(t,apps,installed:installed)
        XCTAssertEqual(found.map{t.nodes[$0.id].name},["org.vendor.gone"])
        XCTAssertEqual(installed.match("group.com.apple.notes"),.system);XCTAssertEqual(installed.match("org.demo.other"),.sameVendor("Notes Demo"))
        XCTAssertEqual(installed.match("com.unknown.app"),.none)
    }
    func testOldRuntimesAndUpdates()throws{
        let f=try Fixture()
        for v in ["3.9.1","3.11.4","3.10.0"]{try f.write("Python/versions/"+v+"/bin/x")}
        try f.write("Library/Application Support/Demo/Updates/old.zip")
        try f.fm.setAttributes([.modificationDate:Date(timeIntervalSinceNow:-200*86400)],ofItemAtPath:f.url("Library/Application Support/Demo/Updates/old.zip").path)
        let t=try f.scan(),items=try OrphanAnalyzer().analyze(t,ApplicationAnalyzer().analyze(t))
        XCTAssertEqual(Set(items.map{t.nodes[$0.id].name}),["3.9.1","3.10.0","old.zip"])
        XCTAssertTrue(items.allSatisfy{$0.confidence == .possible && !$0.regenerable})
    }
}
