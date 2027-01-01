import Foundation
import MachO
/// One architecture of an executable, library or plug-in. Parsed from load commands, never executed.
struct MachOImage:Sendable,Equatable{
    enum Kind:Sendable{case library,weak,reexport}
    struct Load:Sendable,Equatable{let path:String;let kind:Kind}
    var architecture:String
    var fileType:UInt32
    var installName:String?
    var loads=[Load]()
    var rpaths=[String]()
    var executable:Bool{fileType==UInt32(MH_EXECUTE)}
}
enum MachO{
    /// For the whole file, because several architectures can point to the same bytes.
    private static let commandLimit=8*1024*1024
    /// Returns an empty list for files that are not Mach-O. Throws for damaged or changed files.
    static func read(_ file:LocalReader)throws->[MachOImage]{
        guard file.info.size>=28 else{return []}
        let head=try file.read(at:0,count:8)
        let magic=head.number(0,little:false)
        var left=commandLimit
        if magic==0xcafebabe || magic==0xcafebabf{
            // Java class files share this magic. Their second word is a version number of at least 45.
            let count=Int(head.number(4,little:false)),wide=magic==0xcafebabf,stride=wide ? 32:20
            guard (1..<40).contains(count) else{return []}
            let table=try file.read(at:8,count:count*stride)
            var result=[MachOImage]()
            for i in 0..<count{
                let base=i*stride
                let offset=wide ? table.wide(base+8):Int64(table.number(base+8,little:false))
                let size=wide ? table.wide(base+16):Int64(table.number(base+12,little:false))
                guard offset>0,size>=28,offset<=file.info.size,size<=file.info.size-offset else{throw FileReadError.malformed}
                if let image=try slice(file,offset,size,&left){result.append(image)}
            }
            return result
        }
        return try slice(file,0,file.info.size,&left).map{[$0]} ?? []
    }
    private static func slice(_ file:LocalReader,_ start:Int64,_ size:Int64,_ left:inout Int)throws->MachOImage?{
        let head=try file.read(at:start,count:28)
        let little:Bool,wide:Bool
        switch head.number(0,little:true){
        case MH_MAGIC_64:little=true;wide=true
        case MH_MAGIC:little=true;wide=false
        case MH_CIGAM_64:little=false;wide=true
        case MH_CIGAM:little=false;wide=false
        default:return nil
        }
        let count=Int(head.number(16,little:little)),length=Int(head.number(20,little:little)),header=wide ? 32:28
        guard count<=100_000,length<=left,Int64(header+length)<=size else{throw FileReadError.malformed}
        left-=length
        let data=try file.read(at:start+Int64(header),count:length)
        var image=MachOImage(architecture:name(head.number(4,little:little),head.number(8,little:little)),fileType:head.number(12,little:little))
        var position=0
        for _ in 0..<count{
            guard position+8<=length else{throw FileReadError.malformed}
            let command=data.number(position,little:little),amount=Int(data.number(position+4,little:little))
            guard amount>=8,amount<=length-position else{throw FileReadError.malformed}
            func text()throws->String{
                guard amount>=12 else{throw FileReadError.malformed}
                let offset=Int(data.number(position+8,little:little))
                guard offset>=12,offset<amount else{throw FileReadError.malformed}
                let bytes=data[(data.startIndex+position+offset)..<(data.startIndex+position+amount)].prefix{$0 != 0}
                // macOS cannot open longer paths either.
                guard bytes.count<PATH_MAX,let value=String(bytes:bytes,encoding:.utf8),!value.isEmpty else{throw FileReadError.malformed}
                return value
            }
            switch command{
            case UInt32(LC_LOAD_DYLIB):image.loads.append(.init(path:try text(),kind:.library))
            case UInt32(truncatingIfNeeded:LC_LOAD_WEAK_DYLIB):image.loads.append(.init(path:try text(),kind:.weak))
            case UInt32(truncatingIfNeeded:LC_REEXPORT_DYLIB):image.loads.append(.init(path:try text(),kind:.reexport))
            case UInt32(truncatingIfNeeded:LC_RPATH):image.rpaths.append(try text())
            case UInt32(LC_ID_DYLIB):image.installName=try text()
            default:break
            }
            position+=amount
        }
        return image
    }
    private static func name(_ type:UInt32,_ subtype:UInt32)->String{
        switch type{
        case 0x0100000c:return subtype & 0xffffff==2 ? "arm64e":"arm64"
        case 0x01000007:return "x86_64"
        case 7:return "i386"
        case 12:return "arm"
        case 18:return "ppc"
        case 0x01000012:return "ppc64"
        default:return "cpu-\(type)"
        }
    }
}
private extension Data{
    func number(_ at:Int,little:Bool)->UInt32{
        guard at>=0,at+4<=count else{return 0}
        let value=withUnsafeBytes{$0.loadUnaligned(fromByteOffset:at,as:UInt32.self)}
        return little ? UInt32(littleEndian:value):UInt32(bigEndian:value)
    }
    func wide(_ at:Int)->Int64{
        guard at>=0,at+8<=count else{return 0}
        return Int64(clamping:withUnsafeBytes{UInt64(bigEndian:$0.loadUnaligned(fromByteOffset:at,as:UInt64.self))})
    }
}
