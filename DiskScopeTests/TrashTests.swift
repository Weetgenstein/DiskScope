import XCTest
final class TrashTests:XCTestCase {
    func testReplacementRefused()throws{
        let f=try Fixture()
        try f.write("store/one")
        let t=try f.scan()
        let plan=try TrashPlan.prepare(t,[f.id("store",t),f.id("store/one",t)])
        XCTAssertEqual(plan.targets.count,1)
        try f.write("store/one",Data([6,3,1]))
        let outcome=plan.executeAfterConfirmation(running:[])
        XCTAssertTrue(outcome.moved.isEmpty)
        XCTAssertTrue(f.fm.fileExists(atPath:f.url("store/one").path))
        XCTAssertThrowsError(try TrashPlan.prepare(t,[0]))
    }
    func testProtected() {
        for path in ["/","/System/Library/CoreServices","/System/Volumes/Data/usr/bin","/private/var/db","/Users","/Applications","/bin/ls"]{
            XCTAssertTrue(TrashPlan.protected(path))
        }
    }
    func testNativeTrashOnlyTemporaryFile()throws{
        let f=try Fixture()
        let name="DiskScope-Trash-Test-"+UUID().uuidString+".txt"
        let src=try f.write(name)
        let tree=try f.scan()
        let i=try f.id(name,tree)
        let plan=try TrashPlan.prepare(tree,[i])
        let result=plan.executeAfterConfirmation(running:[])
        XCTAssertEqual(result.moved,[src.path],result.failed.joined())
        XCTAssertFalse(f.fm.fileExists(atPath:src.path))
    }
}
