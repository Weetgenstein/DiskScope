import Foundation
import XCTest
func checkIndex(_ tree:Tree,_ dir:URL)throws {
let fm=FileManager.default
let cache=Cache(folder:dir.deletingLastPathComponent().appendingPathComponent(UUID().uuidString))
defer{try? fm.removeItem(at:cache.folder)}
try cache.update(tree,Control())
guard let copy=try cache.connect().load(dir.path) else{throw IndexFailure.invalid}
XCTAssert(copy.nodes.count==tree.nodes.count && copy.nodes[0].allocated==tree.nodes[0].allocated)
let p=dir.appendingPathComponent("一/t")
try Data([5,6]).write(to:p)
var c=Changes();c.add(p.path,0)
let t=try Scanner().scan(dir.path,reuse:copy,dirty:c.paths)
XCTAssert(t.lookup(p.path) != nil && t.nodes.count==tree.nodes.count+1)
c.add(dir.path,1);XCTAssert(c.all)
try Data("corrupt".utf8).write(to:URL(fileURLWithPath:cache.file))
try cache.update(t,Control());let restored=try cache.connect().load()
XCTAssert(restored?.nodes.count==t.nodes.count)
print("PASS index reload, incremental, lost-event flag, corruption recovery")
}
