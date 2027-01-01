import XCTest
import CoreServices
final class ChangesTests:XCTestCase {
    @MainActor func testLiveEvents()throws{
        let f=try Fixture()
        let changed=expectation(description:"FSEvents creation");changed.assertForOverFulfill=false
        let folder=f.dir.path
        let stream=try XCTUnwrap(Events(f.dir.path,skip:f.url("unrelated").path){change in
            if change.paths.contains(folder) && !change.paths.contains(folder+"/new"){changed.fulfill()}
        })
        try f.write("new")
        wait(for:[changed],timeout:6)
        withExtendedLifetime(stream){}
    }
    func testMovesRenameDelete()throws{
        let f=try Fixture()
        try f.write("a/existing")
        try f.folder("b")
        let old=try f.scan()
        try f.fm.moveItem(at:f.url("a/existing"),to:f.url("b/renamed"))
        try f.write("a/new")
        var set=Changes()
        set.add(f.url("a/existing").path,0);set.add(f.url("b/renamed").path,0)
        let updated=try Scanner().scan(f.dir.path,reuse:old,dirty:set.paths)
        XCTAssertNil(updated.lookup(f.url("a/existing").path))
        XCTAssertNotNil(updated.lookup(f.url("b/renamed").path))
        try f.fm.removeItem(at:f.url("a/new"))
        let after=try Scanner().scan(f.dir.path,reuse:updated,dirty:set.paths)
        XCTAssertEqual(after.files,1)
        XCTAssertEqual(after.nodes[0].logical,try f.scan().nodes[0].logical)
        set.add(f.dir.path,UInt32(kFSEventStreamEventFlagKernelDropped))
        XCTAssertTrue(set.all)
    }
    func testPausedCancellation(){
        let token=Control()
        token.pause(true)
        let e=expectation(description:"worker unblocks on cancellation")
        DispatchQueue.global().async{XCTAssertFalse(token.ready());e.fulfill()}
        Thread.sleep(forTimeInterval:0.05)
        let start=ProcessInfo.processInfo.systemUptime
        token.cancel();wait(for:[e],timeout:0.5)
        print("paused cancellation seconds",ProcessInfo.processInfo.systemUptime-start)
    }
    func testPauseResume()throws{
        let token=Control()
        token.pause(true)
        let e=expectation(description:"pause resumes")
        DispatchQueue.global().async{XCTAssertTrue(token.ready());e.fulfill()}
        token.pause(false);wait(for:[e],timeout:1)
    }
    func testMultipleSiblingsHardlinks()throws{
        let f=try Fixture()
        let first=try f.write("a/primary",Data(repeating:5,count:4096))
        for n in ["b/1","b/2","b/c/3","a/c/4"]{
            try f.folder((n as NSString).deletingLastPathComponent)
            try f.fm.linkItem(at:first,to:f.url(n))
        }
        let tree=try f.scan()
        for key in ["a","b"]{
            let i=try f.id(key,tree)
            XCTAssertEqual(tree.nodes[i].allocated,4096)
            XCTAssertEqual(tree.nodes[i].possible,0)
        }
        XCTAssertEqual(tree.nodes[0].allocated,4096)
        XCTAssertEqual(tree.nodes[0].possible,4096)
        XCTAssertEqual(tree.totals(tree.children(0)).upper,4096)
    }
}
