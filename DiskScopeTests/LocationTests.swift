import SwiftUI
import XCTest
/// Locations are scanned once per session. Later visits show the result that is already there.
@MainActor final class LocationTests:XCTestCase{
    private func wait(_ what:String,_ done:()->Bool)async throws{
        let end=Date(timeIntervalSinceNow:15)
        while !done(){
            guard Date()<end else{XCTFail("Timed out: "+what);throw ScanFailure.cancelled}
            try await Task.sleep(for:.milliseconds(10))
        }
    }
    private func visit(_ m:Workspace,_ path:String)async throws{
        m.visit(path);try await wait("visit"){m.busy==nil && m.loaded}
    }
    func testAFolderInsideTheResultIsNotScannedAgain()async throws{
        let f=try Fixture();try f.write("Home/Documents/x",Data(count:9000));try f.write("Home/Downloads/y",Data(count:5000));try f.write("Apps/z")
        let m=Workspace(isolated:true);defer{m.shutdown()}
        try await visit(m,f.dir.path);let first=m.tree.version,g=m.generation
        m.analyzeDuplicates();try await wait("analysis"){m.analysis.running==nil};m.switchPanel(.duplicates)
        for name in ["Home","Apps","Home/Documents","Home/Downloads"]{
            m.visit(f.url(name).path)
            XCTAssertNil(m.busy,name);XCTAssertEqual(m.selectionPath,f.url(name).path);XCTAssertEqual(m.panel,.columns)
        }
        m.visit(f.dir.path);XCTAssertEqual(m.selected,[]);XCTAssertNil(m.busy)
        XCTAssertEqual(m.tree.version,first);XCTAssertEqual(m.generation,g,"No scan was started");XCTAssertNotNil(m.analysis.duplicates)
        // The button for scanning a folder always reads it.
        m.scan(f.url("Home").path);try await wait("scan"){m.busy==nil && m.loaded};XCTAssertEqual(m.tree.root,f.url("Home").path)
        m.visit(f.url("Apps").path);XCTAssertNil(m.busy);XCTAssertEqual(m.tree.version,first);XCTAssertNotNil(m.analysis.duplicates,"Analyses return with their scan")
    }
    func testSeparateLocationsAreKept()async throws{
        let a=try Fixture(),b=try Fixture();try a.write("one/x",Data(count:3000));try b.write("two/y",Data(count:4000))
        let m=Workspace(isolated:true);defer{m.shutdown()}
        try await visit(m,a.dir.path);let first=m.tree.version
        try await visit(m,b.dir.path);let second=m.tree.version
        m.select([try b.id("two",m.tree)])
        m.visit(a.dir.path);XCTAssertNil(m.busy);XCTAssertEqual(m.tree.version,first);XCTAssertEqual(m.scanRoot,a.dir.path);XCTAssertEqual(m.verification,.verified);XCTAssertEqual(m.selected,[])
        m.visit(b.url("two").path);XCTAssertNil(m.busy);XCTAssertEqual(m.tree.version,second);XCTAssertEqual(m.selectionPath,b.url("two").path)
        // Changes are noted for a result that is not on screen, and read only on request.
        try a.write("one/later");try await wait("note"){m.kept.first?.pending.isEmpty==false}
        XCTAssertFalse(m.changed)
        m.visit(a.dir.path);XCTAssertTrue(m.changed);XCTAssertNil(m.busy);XCTAssertNil(m.tree.lookup(a.url("one/later").path))
        m.update();try await wait("update"){m.busy==nil};XCTAssertNotNil(m.tree.lookup(a.url("one/later").path));XCTAssertFalse(m.changed)
    }
    func testALargerScanReplacesTheSmallerOne()async throws{
        let f=try Fixture();try f.write("Home/x");try f.write("Apps/z")
        let m=Workspace(isolated:true);defer{m.shutdown()}
        try await visit(m,f.url("Home").path);try await visit(m,f.url("Apps").path);XCTAssertEqual(m.kept.count,1)
        try await visit(m,f.dir.path);XCTAssertTrue(m.kept.isEmpty)
        m.visit(f.url("Home").path);XCTAssertNil(m.busy);XCTAssertEqual(m.tree.root,f.dir.path)
    }
    func testAStoppedFirstScanIsRepeated()async throws{
        let f=try Fixture();try f.write("Home/x")
        let m=Workspace(isolated:true);defer{m.shutdown()}
        m.visit(f.dir.path);XCTAssertNotNil(m.progress);let g=m.generation
        m.visit(f.dir.path);XCTAssertEqual(m.generation,g,"A second click does not restart the scan")
        m.receive(try f.scan(),g);XCTAssertFalse(m.loaded,"Progress alone does not show a list")
        m.stop();XCTAssertTrue(m.loaded);XCTAssertEqual(m.verification,.incomplete);XCTAssertEqual(m.incompleteReason?.hasPrefix(L("scan stopped","扫描已停止")),true)
        m.visit(f.url("Home").path);XCTAssertEqual(m.busy,.scan)
        try await wait("scan"){m.busy==nil && m.verification == .verified}
    }
    func testAnInterruptedUpdateIsNotForgotten()async throws{
        let a=try Fixture(),b=try Fixture();try a.write("one/x");try b.write("y")
        let m=Workspace(isolated:true);defer{m.shutdown()}
        try await visit(m,a.dir.path)
        var c=Changes();c.add(a.url("one/new").path,0);try a.write("one/new");m.changes(c,a.dir.path);XCTAssertTrue(m.changed)
        m.update();XCTAssertFalse(m.changed);m.stop();XCTAssertTrue(m.changed);XCTAssertEqual(m.verification,.verified)
        m.update();m.visit(b.dir.path);try await wait("other"){m.busy==nil && m.loaded}
        m.visit(a.dir.path);XCTAssertTrue(m.changed);m.update();try await wait("update"){m.busy==nil};XCTAssertNotNil(m.tree.lookup(a.url("one/new").path))
    }
    func testARefusedFolderIsReadAgainWhenOpened()async throws{
        let f=try Fixture();try f.write("Home/Documents/x");try f.write("Home/Desktop/y");try f.write("other/z")
        let closed=["Home/Documents","Home/Desktop"].map{f.url($0).path}
        for p in closed{guard chmod(p,0)==0 else{throw XCTSkip("Cannot restrict synthetic fixture")}}
        defer{for p in closed{_ = chmod(p,0o700)}}
        let m=Workspace(isolated:true);defer{m.shutdown()}
        try await visit(m,f.dir.path);XCTAssertEqual(m.tree.denied,2)
        for p in closed{_ = chmod(p,0o700)}
        // An update must not try refused folders by itself.
        var c=Changes();c.add(f.url("Home/new").path,0);try f.write("Home/new");m.changes(c,f.dir.path);m.update();try await wait("update"){m.busy==nil}
        XCTAssertNotNil(m.tree.lookup(f.url("Home/new").path));XCTAssertEqual(m.tree.denied,2)
        m.visit(closed[0]);XCTAssertEqual(m.busy,.scan);try await wait("retry"){m.busy==nil}
        XCTAssertNotNil(m.tree.lookup(closed[0]+"/x"));XCTAssertEqual(m.tree.denied,1,"Only the folder that was opened is tried again");XCTAssertEqual(m.selectionPath,closed[0])
    }
    func testAMissingLocationIsNotShownFromMemory()async throws{
        let a=try Fixture(),b=try Fixture();try a.write("disk/x");try b.write("y")
        let m=Workspace(isolated:true);defer{m.shutdown()}
        try await visit(m,a.url("disk").path);try await visit(m,b.dir.path)
        try a.fm.moveItem(at:a.url("disk"),to:a.url("ejected"));try await wait("note"){m.kept.first?.pending.gone==true}
        m.visit(a.url("disk").path);try await wait("failure"){m.busy==nil};XCTAssertFalse(m.loaded);XCTAssertTrue(m.failed);m.notice=nil
        m.visit(b.dir.path);XCTAssertNil(m.busy);XCTAssertTrue(m.loaded)
        // The same for the result on screen, once the folder is back with other contents.
        try b.fm.moveItem(at:b.dir,to:a.url("moved"));try await wait("note"){m.pending.gone};try b.write("newer")
        m.visit(b.dir.path);XCTAssertFalse(m.loaded);try await wait("scan"){m.busy==nil};XCTAssertNotNil(m.tree.lookup(b.url("newer").path));XCTAssertNil(m.tree.lookup(b.url("y").path))
    }
    func testASymbolicLinkLeadsToTheSameResult()async throws{
        let f=try Fixture();try f.write("real/x")
        let m=Workspace(isolated:true);defer{m.shutdown()}
        let other="/tmp/"+f.dir.lastPathComponent
        try await visit(m,other);XCTAssertEqual(m.scanRoot,f.dir.path);let v=m.tree.version
        m.visit(other);XCTAssertNil(m.busy);XCTAssertEqual(m.tree.version,v)
    }
    func testRemovalReadsOnlyItsFolder()async throws{
        let f=try Fixture();try f.write("a/old",Data(count:9000));try f.write("a/stay");try f.write("b/c")
        let m=Workspace(isolated:true);defer{m.shutdown()}
        try await visit(m,f.dir.path);let before=m.tree
        try f.write("b/unseen");var c=Changes();c.add(f.url("b/unseen").path,0);m.changes(c,f.dir.path)
        try f.fm.removeItem(at:f.url("a/old"))
        m.trashResult(.init(moved:[f.url("a/old").path]),[f.url("a/old").path],f.dir.path,m.generation)
        XCTAssertEqual(m.busy,.scan);try await wait("refresh"){m.busy==nil}
        XCTAssertEqual(m.tree.origin,before.version,"Only an update, not a complete scan")
        XCTAssertNil(m.tree.lookup(f.url("a/old").path));XCTAssertNotNil(m.tree.lookup(f.url("a/stay").path));XCTAssertLessThan(m.tree.nodes[0].allocated,before.nodes[0].allocated)
        XCTAssertNil(m.tree.lookup(f.url("b/unseen").path));XCTAssertTrue(m.changed,"Other changes are still pending")
    }
    func testRemovalAloneLeavesNoNote()async throws{
        let f=try Fixture();try f.write("a/old/inner",Data(count:9000));try f.write("a/stay")
        let away=try Fixture(),m=Workspace(isolated:true);defer{m.shutdown()}
        try await Task.sleep(for:.milliseconds(500)) // As in confirmTrash, see there.
        try await visit(m,f.dir.path)
        try await Task.sleep(for:.seconds(2.5));XCTAssertFalse(m.changed)
        try f.fm.moveItem(at:f.url("a/old"),to:away.url("old"));try await Task.sleep(for:.milliseconds(500))
        m.trashResult(.init(moved:[f.url("a/old").path]),[f.url("a/old").path],f.dir.path,m.generation)
        try await wait("refresh"){m.busy==nil};try await Task.sleep(for:.seconds(3));XCTAssertFalse(m.changed)
    }
    /// Real change reports name files. Only their folders are noted, which has to lead to the same result as a complete scan.
    func testAnUpdateEqualsACompleteScan()async throws{
        func state(_ t:Tree)->[String]{t.nodes.indices.map{"\(t.path($0))|\(t.nodes[$0].logical)|\(t.nodes[$0].allocated)|\(t.nodes[$0].possible)|\(t.nodes[$0].info.folder ? 0:t.nodes[$0].info.links)"}.sorted()}
        let f=try Fixture()
        for a in 0..<6{for b in 0..<4{try f.write("d\(a)/s\(b)/file",Data(count:2000*(a+b+1)))}}
        try f.write("d0/linked",Data(count:9000));try f.fm.linkItem(at:f.url("d0/linked"),to:f.url("d5/s1/link"))
        let m=Workspace(isolated:true);defer{m.shutdown()}
        try await Task.sleep(for:.milliseconds(500));try await visit(m,f.dir.path);let first=m.tree.version
        let h=try FileHandle(forWritingTo:f.url("d1/s1/file"));try h.seekToEnd();try h.write(contentsOf:Data(count:70_000));try h.close()
        let l=try FileHandle(forWritingTo:f.url("d0/linked"));try l.seekToEnd();try l.write(contentsOf:Data(count:30_000));try l.close()
        try f.fm.removeItem(at:f.url("d2/s2"));try f.fm.moveItem(at:f.url("d3"),to:f.url("d4/moved"));try f.fm.moveItem(at:f.url("d1/s0/file"),to:f.url("d1/s0/renamed"))
        try f.fm.removeItem(at:f.url("d1/s3/file"));try f.write("d1/s3/file/now a folder");try f.fm.removeItem(at:f.url("d5/s0"));try f.write("d5/s0",Data(count:500))
        try await Task.sleep(for:.seconds(4));XCTAssertTrue(m.changed);XCTAssertFalse(m.pending.all)
        m.update();try await wait("update"){m.busy==nil && m.tree.version != first}
        XCTAssertEqual(m.tree.origin,first);XCTAssertEqual(state(m.tree),state(try f.scan()))
    }
    func testSidebarAndMenuEntries(){
        XCTAssertEqual(Panel.views,[.columns,.treemap,.sunburst]);XCTAssertTrue(Panel.analyses.contains(.applications))
        XCTAssertFalse(DiskLocation.primary.contains{$0.path==DataVolume.mount})
    }
    func testHighlightFollowsTheFolder()async throws{
        let f=try Fixture();try f.write("Home/Documents/x");try f.write("else/z")
        let m=Workspace(isolated:true);defer{m.shutdown()};try await visit(m,f.dir.path)
        let all=["","Home","Home/Documents"].map{DiskLocation(path:$0.isEmpty ? f.dir.path:f.url($0).path,title:$0,symbol:"")}
        XCTAssertEqual(m.place(in:all+[DiskLocation(path:"/",title:"",symbol:"")]),f.dir.path)
        m.visit(f.url("Home/Documents").path);XCTAssertEqual(m.place(in:all),f.url("Home/Documents").path)
        m.visit(f.url("Home").path);XCTAssertEqual(m.place(in:all),f.url("Home").path)
        m.visit(f.url("else").path);XCTAssertEqual(m.place(in:all),f.dir.path)
    }
}
