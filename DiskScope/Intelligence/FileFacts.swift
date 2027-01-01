import Foundation
import UniformTypeIdentifiers
/// File formats recognised from a few bytes. Reads at most three small blocks of a local file.
enum FileSignature:String,Sendable{
    case machO,script,sqlite,zip,gzip,xar,pdf,png,jpeg,gif,diskImage,qcow2,partitionTable,linuxVolume,plist,java,audioVideo,empty,unknown
    static func read(_ file:LocalReader)throws->Self{
        let size=file.info.size
        guard size>0 else{return .empty}
        let head=try file.read(at:0,count:Int(min(size,4096)))
        func starts(_ bytes:[UInt8],_ at:Int=0)->Bool{head.count>=at+bytes.count && head[at..<at+bytes.count].elementsEqual(bytes)}
        func text(_ s:String,_ at:Int=0)->Bool{starts(Array(s.utf8),at)}
        if text("SQLite format 3\0"){return .sqlite}
        if text("PK\u{3}\u{4}") || text("PK\u{5}\u{6}"){return .zip}
        if starts([0x1f,0x8b]){return .gzip}
        if text("xar!"){return .xar}
        if text("%PDF-"){return .pdf}
        if starts([0x89,0x50,0x4e,0x47]){return .png}
        if starts([0xff,0xd8,0xff]){return .jpeg}
        if text("GIF8"){return .gif}
        if starts([0x51,0x46,0x49,0xfb]){return .qcow2}
        if text("bplist") || text("<?xml") && String(decoding:head.prefix(300),as:UTF8.self).contains("plist"){return .plist}
        if text("#!"){return .script}
        if text("ftyp",4) || text("ID3") || text("RIFF") || text("fLaC"){return .audioVideo}
        if text("EFI PART",512){return .partitionTable}
        if starts([0x53,0xef],0x438){return .linuxVolume}
        if let images=try? MachO.read(file),!images.isEmpty{return .machO}
        if starts([0xca,0xfe,0xba,0xbe]){return .java}
        if size>512,try file.read(at:size-512,count:4).elementsEqual(Array("koly".utf8)){return .diskImage}
        return .unknown
    }
    var title:String?{
        switch self{
        case .machO:L("Program or library (Mach-O)","程序或动态库（Mach-O）")
        case .script:L("Script","脚本")
        case .sqlite:L("SQLite database","SQLite 数据库")
        case .zip:L("ZIP-based archive or document","ZIP 格式的压缩包或文档")
        case .gzip:L("Gzip archive","Gzip 压缩包")
        case .xar:L("Installer package archive","安装包归档")
        case .pdf:L("PDF document","PDF 文档")
        case .png,.jpeg,.gif:L("Image","图片")
        case .diskImage:L("Apple disk image","Apple 磁盘映像")
        case .qcow2:L("QEMU virtual disk","QEMU 虚拟磁盘")
        case .partitionTable:L("Disk image with a partition table","带分区表的磁盘镜像")
        case .linuxVolume:L("Linux volume image (ext2, ext3 or ext4)","Linux 卷镜像（ext2、ext3 或 ext4）")
        case .plist:L("Property list","属性列表")
        case .java:L("Java class file","Java 类文件")
        case .audioVideo:L("Audio or video","音频或视频")
        case .empty:L("Empty file","空文件")
        case .unknown:nil
        }
    }
    var virtualDisk:Bool{[.qcow2,.partitionTable,.linuxVolume].contains(self)}
}
/// Verified facts are read from the file or its metadata. Everything else is an inference from a local rule.
struct Finding:Sendable,Equatable,Identifiable{
    let text:String
    let verified:Bool
    var id:String{text}
}
enum Advice:Sendable{
    case keep,review,rebuildable
    var title:String{
        switch self{
        case .keep:L("Keep","建议保留")
        case .review:L("Review before removing","核实后再决定")
        case .rebuildable:L("Can usually be removed after quitting the app","退出应用后通常可以清理")
        }
    }
}
struct Explanation:Sendable{
    var what=""
    var owner=L("Unknown","未知")
    var ownerConfidence=Confidence.unknown
    var purpose=""
    var size=""
    var regenerable:Bool?
    var impact=""
    var dependencies=""
    var advice=Advice.review
    var evidence=[Finding]()
    var uncertainty=[String]()
    var regenerableText:String{
        switch regenerable{
        case true:L("Usually yes, may need a download","通常可以，可能需要重新下载")
        case false:L("No, or only from a backup","不能，或只能从备份恢复")
        default:L("Unknown","未知")
        }
    }
}
