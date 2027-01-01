import Foundation
enum FileReadError:Error{case unavailable,changed,malformed,tooLarge}
/// A descriptor for verified, local regular files only. Analysis must explicitly request content.
final class LocalReader {
    private let fd:Int32
    let path:String
    let info:DSInfo
    init(path:String,expected:DSInfo?=nil)throws {
        self.path=path
        let current=ds_info(path)
        guard current.regular,current.error==0,!current.cloud,!path.hasSuffix(".icloud"),expected?.same(current) ?? true else{throw FileReadError.unavailable}
        let handle=ds_read(path,current)
        guard handle>=0 else{throw FileReadError.changed}
        fd=handle;info=current
    }
    convenience init(_ t:Tree,_ id:Int)throws{try self.init(path:t.path(id),expected:t.nodes[id].info)}
    deinit{close(fd)}
    func read(at offset:Int64,count:Int)throws->Data{
        guard offset>=0,count>=0,count<=32*1024*1024,offset<=info.size,Int64(count)<=info.size-offset else{throw FileReadError.malformed}
        var data=Data(count:count)
        try data.withUnsafeMutableBytes{ bytes in
            guard let base=bytes.baseAddress else{return}
            var done=0
            while done<count {
                let n=pread(fd,base.advanced(by:done),count-done,offset+Int64(done))
                if n<0 && errno==EINTR {continue}
                guard n>0 else{throw FileReadError.changed}
                done+=n
            }
        }
        return data
    }
    /// Size of the resource fork, a second content that some Mac files have. Files compressed by macOS hide their own.
    func forkSize()throws->Int{
        let n=fgetxattr(fd,XATTR_RESOURCEFORK_NAME,nil,0,0,0)
        if n>=0{return n}
        guard [ENOATTR,ENOTSUP,EPERM].contains(errno) else{throw FileReadError.changed}
        return 0
    }
    func fork(at offset:Int,count:Int)throws->Data{
        var data=Data(count:count)
        let n=data.withUnsafeMutableBytes{fgetxattr(fd,XATTR_RESOURCEFORK_NAME,$0.baseAddress,count,UInt32(offset),0)}
        guard n==count else{throw FileReadError.changed}
        return data
    }
    func data(limit:Int=2*1024*1024)throws->Data{
        guard info.size<=limit else{throw FileReadError.tooLarge}
        let value=try read(at:0,count:Int(info.size))
        try verify();return value
    }
    func verify()throws{guard info.same(ds_info(path)) else{throw FileReadError.changed}}
    static func plist(_ path:String)->[String:Any]?{
        guard let data=try? LocalReader(path:path).data() else{return nil}
        return try? PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any]
    }
}
