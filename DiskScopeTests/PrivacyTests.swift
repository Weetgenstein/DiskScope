import XCTest
final class PrivacyTests:XCTestCase {
    func testSessionRequiresUserGesture(){
        var gate=ScanAccess()
        XCTAssertFalse(gate.accepts("/"))
        XCTAssertFalse(gate.accepts("/private/tmp/example"))
        gate.begin("/private/tmp/example")
        XCTAssertTrue(gate.accepts("/private/tmp/example/sub"))
        XCTAssertFalse(gate.accepts("/private/tmp/example2"))
        gate.record("/private/tmp/example",["/private/tmp/example/blocked"])
        XCTAssertFalse(gate.accepts("/private/tmp/example/blocked/file"))
        XCTAssertTrue(gate.accepts("/private/tmp/example/blocked2"))
        gate.end()
        XCTAssertFalse(gate.accepts("/private/tmp/example"))
    }
    func testNoAutomaticRetryOfDeniedDirectory()throws{
        let f=try Fixture()
        try f.write("blocked/must-not-be-read")
        try f.write("visible/content")
        let path=f.url("blocked").path
        let protected=try Scanner(denied:[path]).scan(f.dir.path)
        XCTAssertEqual(protected.deniedPaths,[path])
        XCTAssertNil(protected.lookup(f.url("blocked/must-not-be-read").path))
        XCTAssertEqual(protected.denied,1)
        let id=try f.id("blocked",protected)
        XCTAssertTrue(protected.nodes[0].partial)
        XCTAssertEqual(protected.nodes[id].status,L("Permission Denied","权限不足"))
        let update=try Scanner(denied:protected.deniedPaths).scan(f.dir.path,reuse:protected,dirty:[path])
        XCTAssertNil(update.lookup(f.url("blocked/must-not-be-read").path))
        let retry=try f.scan()
        XCTAssertEqual(retry.denied,0)
        XCTAssertEqual(retry.files,2)
    }
    func testOfflineSummaryAfterRootDisappears()throws{
        let f=try Fixture()
        let root=try f.folder("Desktop")
        try f.write("Desktop/note")
        let cache=Cache(folder:f.url("app-index"))
        try cache.update(Scanner().scan(root.path),Control())
        try f.fm.moveItem(at:root,to:f.url("not-mounted"))
        XCTAssertEqual(cache.summary()?.path,root.path)
        XCTAssertEqual(cache.summary()?.count,2)
        XCTAssertNil(try cache.connect().load())
    }
    func testPermissionDeniedRealPOSIX()throws{
        let f=try Fixture()
        try f.write("Downloads/private-item")
        let path=f.url("Downloads").path
        // POSIX permissions are changed on this disposable fixture only.
        guard chmod(path,0)==0 else{throw XCTSkip("Cannot restrict synthetic fixture")}
        defer{_ = chmod(path,0o700)}
        let t=try f.scan()
        XCTAssertEqual(t.denied,1)
        XCTAssertTrue(t.nodes[try f.id("Downloads",t)].info.denied)
        XCTAssertTrue(t.nodes[0].partial)
        XCTAssertNil(t.lookup(f.url("Downloads/private-item").path))
    }
    func testRefusedRootIsPermissionDenied()throws{
        let f=try Fixture()
        try f.write("Documents/private-item")
        let path=f.url("Documents").path
        XCTAssertEqual(Verification.outcome(try Scanner().scan(path)),.verified)
        guard chmod(path,0)==0 else{throw XCTSkip("Cannot restrict synthetic fixture")}
        defer{_ = chmod(path,0o700)}
        let refused=try Scanner().scan(path)
        XCTAssertEqual(Verification.outcome(refused),.denied)
        XCTAssertEqual(refused.deniedPaths,[path])
        XCTAssertEqual(Verification.outcome(try f.scan()),.incomplete)
        // A remembered refusal is not read again until the user asks.
        XCTAssertThrowsError(try Scanner(denied:refused.deniedPaths).scan(path)){
            guard case ScanFailure.invalidRoot(EACCES)=$0 else{XCTFail("\($0)");return}
        }
    }
}
@MainActor final class StartupTests:XCTestCase{
    func testLastScanIsShownWithoutTouchingTheFolder()async throws{
        let f=try Fixture(),root=try f.folder("Desktop")
        try f.write("Desktop/note",Data(count:9000));try f.write("Desktop/sub/inner")
        let cache=Cache(folder:f.url("app-index"))
        XCTAssertNil(cache.restore())
        try cache.update(Scanner().scan(root.path),Control())
        // With the folder gone, any attempt to read it would fail.
        try f.fm.moveItem(at:root,to:f.url("gone"))
        let last=try XCTUnwrap(cache.restore())
        XCTAssertEqual(last.files,2);XCTAssertNotNil(last.lookup(root.path+"/sub/inner"));XCTAssertEqual(last.nodes[0].logical>=9000,true)
        let m=Workspace(isolated:true);defer{m.shutdown()}
        m.scanRoot=last.root;m.publish(last,state:.cached)
        XCTAssertTrue(m.cachedOnly);XCTAssertNil(m.access.root);XCTAssertNil(m.events)
        XCTAssertFalse(FileCell.exactIcons);XCTAssertFalse(m.canAnalyze)
        m.select([1]);XCTAssertFalse(m.canTrash)
        try f.fm.moveItem(at:f.url("gone"),to:root);try f.write("Desktop/later")
        m.rescan()
        let end=Date(timeIntervalSinceNow:10)
        while m.busy != nil,Date()<end{try await Task.sleep(for:.milliseconds(10))}
        XCTAssertEqual(m.verification,.verified);XCTAssertFalse(m.cachedOnly);XCTAssertEqual(m.tree.files,3);XCTAssertTrue(FileCell.exactIcons)
    }
}
