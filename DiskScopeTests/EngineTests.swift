import Foundation
import XCTest
final class EngineTests: XCTestCase {
func testScanAndIndex() throws {
let fm=FileManager.default,dir=URL(fileURLWithPath:"/private/tmp").appendingPathComponent(UUID().uuidString)
try fm.createDirectory(at:dir,withIntermediateDirectories:true)
defer{try? fm.removeItem(at:dir)}
func url(_ name:String)->URL{dir.appendingPathComponent(name)}
try fm.createDirectory(at:url("一/二/三"),withIntermediateDirectories:true)
let name="一/二/三/日本語\n $ x"
try Data(repeating:1,count:34012).write(to:url(name))
try fm.linkItem(at:url(name),to:url("b"))
try fm.createSymbolicLink(at:url("一/loop"),withDestinationURL:dir)
try Data([1]).write(to:url("rootfs.img"))
let handle=try FileHandle(forWritingTo:url("rootfs.img"))
try handle.truncate(atOffset:10740000000);try handle.close()
let t=try Scanner().scan(dir.path)
for i in t.nodes.indices {let a=t.nodes[i],f=ds_info(t.path(i)); XCTAssert(f.same(a.info),"metadata \(i) \(a.info.ino) \(f.ino) \(a.info.changed) \(f.changed)");if !f.folder {XCTAssert(a.logical==f.size && a.allocated==f.disk)}}
let ids=try [name,"b","一","rootfs.img"].map{n in guard let i=t.lookup(url(n).path) else{throw ScanFailure.invalidRoot(-1)};return i}
XCTAssert(t.nodes.count==8 && t.nodes[0].logical==10740034012+ds_info(url("一/loop").path).size)
XCTAssert(t.nodes[ids[3]].allocated<1000000 && t.nodes[ids[0]].possible==0)
XCTAssert(t.totals([ids[0],ids[1]]).upper==t.nodes[ids[1]].allocated && t.normalized(ids).count==3)
let c=Control();c.cancel()
do{_=try Scanner(control:c).scan(dir.path);XCTFail("Expected cancellation")}catch ScanFailure.cancelled{}
print("PASS scanner, links, sparse, Unicode, selection, cancellation")
try checkIndex(t,dir)
}
}
