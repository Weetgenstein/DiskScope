import Foundation
import XCTest
final class Fixture {
    let dir=URL(fileURLWithPath:"/private/tmp").appendingPathComponent("DiskScope-test-"+UUID().uuidString)
    let fm=FileManager.default
    init()throws{try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])}
    deinit{try? fm.removeItem(at:dir)}
    func url(_ name:String)->URL{dir.appendingPathComponent(name)}
    @discardableResult func folder(_ name:String)throws->URL{
        let p=url(name);try fm.createDirectory(at:p,withIntermediateDirectories:true);return p
    }
    @discardableResult func write(_ name:String,_ data:Data=Data("fixture".utf8))throws->URL{
        let p=url(name)
        try fm.createDirectory(at:p.deletingLastPathComponent(),withIntermediateDirectories:true)
        try data.write(to:p);return p
    }
    func plist(_ name:String,_ dict:[String:Any])throws{
        try write(name,PropertyListSerialization.data(fromPropertyList:dict,format:.xml,options:0))
    }
    func scan()throws->Tree{try Scanner().scan(dir.path)}
    func id(_ name:String,_ t:Tree)throws->Int{try XCTUnwrap(t.lookup(url(name).path))}
}
