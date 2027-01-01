import XCTest
final class DuplicateTests:XCTestCase {
    func testAnacondaAndIBKR()throws{
        let f=try Fixture()
        let a=try f.write("anaconda/envs/1/lib/libonedal_core.dylib",Data(repeating:0x70,count:1024))
        try f.write("anaconda/envs/2/lib/libonedal_core.dylib",Data(repeating:0x70,count:1024))
        try f.fm.linkItem(at:a,to:f.url("linked.dylib"))
        for app in ["IB Gateway","Trader Workstation"]{
            try f.write(app+".app/Contents/jre/core.jar",Data(repeating:3,count:100000))
        }
        let t=try f.scan()
        let found=try DuplicateAnalyzer().find(t)
        XCTAssertEqual(found.groups.count,2)
        XCTAssertEqual(found.groups.map{$0.members.count},[2,2])
        XCTAssertEqual(found.groups.map{$0.all.count},[2,3])
        XCTAssertEqual(found.groups.first?.contexts.count,2)
        XCTAssertEqual(found.groups.first?.digest?.count,64)
        XCTAssertEqual(try DuplicateAnalyzer(minimum:2048).find(t).groups.count,1)
        XCTAssertEqual(try DuplicateAnalyzer(extensions:["dylib"]).find(t).groups.count,1)
        XCTAssertEqual(try DuplicateAnalyzer().find(t,under:f.id("anaconda",t)).groups.first?.all.count,2)
    }
    func testClones()throws{
        let f=try Fixture()
        let a=try f.write("source",Data(repeating:27,count:1024*1024))
        if clonefile(a.path,f.url("clone").path,0) != 0 {throw XCTSkip("clonefile unavailable")}
        let t=try f.scan()
        let result=try DuplicateAnalyzer().find(t)
        let group=try XCTUnwrap(result.groups.first)
        XCTAssertEqual(group.members.count,2)
        XCTAssertEqual(group.clones.count,2)
    }
    func testChangedAndHiddenDifference()throws{
        let f=try Fixture()
        var data=Data(repeating:3,count:100000)
        try f.write("a",data);try f.write("b",data)
        data[7011]=4
        try f.write("c",data)
        let t=try f.scan()
        try f.write("b",Data([1]))
        let result=try DuplicateAnalyzer().find(t)
        XCTAssertTrue(result.groups.isEmpty)
        XCTAssertGreaterThanOrEqual(result.changed,1)
        let token=Control();token.cancel()
        XCTAssertThrowsError(try DuplicateAnalyzer(control:token).find(t))
    }
    func testCloudFlagSkipped()throws{
        let f=try Fixture()
        try f.write(".blocked.icloud");try f.write("b")
        var t=try f.scan()
        let b=try f.id("b",t);t.nodes[b].info.flags |= 0x40000000
        let result=try DuplicateAnalyzer().find(t)
        XCTAssertEqual(result.skippedCloud,2)
        XCTAssertEqual(result.verified,0)
    }
}
