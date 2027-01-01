import Foundation
import MachO
/// A reference from one file to another. `state` tells verified facts apart from what cannot be known without running code.
struct Reference:Sendable,Identifiable,Equatable{
    enum Kind:String,Sendable{
        case library,weak,reexport,symbolicLink,hardLink,package
        var title:String{
            switch self{
            case .library:L("Library","动态库")
            case .weak:L("Optional library","可选动态库")
            case .reexport:L("Re-exported library","重新导出的库")
            case .symbolicLink:L("Symbolic link","符号链接")
            case .hardLink:L("Hard link","硬链接")
            case .package:L("Package","软件包")
            }
        }
    }
    enum State:Sendable{
        case found,system,missing,absentOptional,unresolved
        var title:String{
            switch self{
            case .found:L("Found","已找到")
            case .system:L("System component","系统组件")
            case .missing:L("Missing","缺失")
            case .absentOptional:L("Optional, not present","可选，未安装")
            case .unresolved:L("Cannot be determined","无法确定")
            }
        }
    }
    var source:String
    var target:String
    var resolved:String?
    var kind:Kind
    var state:State
    var note=""
    var id:String{source+"\u{0}"+target+"\u{0}"+kind.rawValue}
}
/// Applies dyld's documented search rules using file metadata only.
struct LibraryResolver{
    /// The program that loads the file. Needed for @executable_path and inherited run paths.
    var executable:String?
    var inherited=[String]()
    var exists:(String)->Bool={let i=ds_info($0);return i.error==0 && !i.folder}
    /// Path text left to look up for this file, about 20,000 paths of usual length.
    /// A crafted file can combine thousands of libraries with thousands of long search paths.
    final class Allowance{
        private var left=4_000_000
        func take(_ size:Int)->Bool{left-=max(200,size);return left>=0}
    }
    var allowance=Allowance()
    static func shared(_ path:String)->Bool{path.withCString{_dyld_shared_cache_contains_path($0)}}
    func expand(_ path:String,loader:String)->String?{
        func join(_ base:String,_ token:String)->String{
            lexicalPath((base as NSString).deletingLastPathComponent+"/"+path.dropFirst(token.count))
        }
        if path=="@loader_path" || path.hasPrefix("@loader_path/"){return join(loader,"@loader_path")}
        if path=="@executable_path" || path.hasPrefix("@executable_path/"){return executable.map{join($0,"@executable_path")}}
        return path.hasPrefix("/") ? lexicalPath(path):nil
    }
    func resolve(_ load:MachOImage.Load,in image:MachOImage,at loader:String)->Reference{
        let kind:Reference.Kind=load.kind == .weak ? .weak:load.kind == .reexport ? .reexport:.library
        var result=Reference(source:loader,target:load.path,kind:kind,state:.missing)
        var spent = !allowance.take(load.path.utf8.count)
        func accept(_ path:String)->Bool{
            guard !spent else{return false}
            if exists(path){result.resolved=path;result.state=Self.system(path) ? .system:.found;return true}
            if Self.shared(path){result.resolved=path;result.state = .system;return true}
            return false
        }
        if load.path.hasPrefix("@rpath/"){
            let name=String(load.path.dropFirst(7))
            var tried=[String](),more=0,open=false
            search:for list in [image.rpaths,inherited]{
                for entry in list{
                    guard !spent,allowance.take(entry.utf8.count+name.utf8.count) else{spent=true;break search}
                    guard let base=expand(entry,loader:loader) else{open=true;continue}
                    let path=lexicalPath(base+"/"+name)
                    if accept(path){return result}
                    if tried.count<8{tried.append(path)}else{more+=1}
                }
            }
            if accept("/usr/lib/swift/"+name){return result}
            // A library can rely on run paths of a program that is not known here.
            if !image.executable && executable==nil || open || tried.isEmpty{
                result.state = .unresolved
                result.note=L("Depends on the program that loads this file","取决于加载此文件的程序")
            }else{result.note=L("Searched","已查找")+" · "+tried.joined(separator:", ")+(more>0 ? " +\(more)":"")}
        }else if let path=expand(load.path,loader:loader){
            if accept(path){return result}
            result.note=L("Searched","已查找")+" · "+path
        }else{
            result.state = .unresolved
            result.note=L("Depends on the program that loads this file","取决于加载此文件的程序")
        }
        if spent{
            result.state = .unresolved
            result.note=L("Not checked. This file lists too many search paths.","未核对，此文件列出的查找路径过多。")
        }
        if load.kind == .weak && result.state == .missing{result.state = .absentOptional}
        return result
    }
    static func system(_ path:String)->Bool{
        let path=DataVolume.short(path)
        return ["/usr/lib/","/System/","/Library/Apple/"].contains{path.hasPrefix($0)}
    }
}
