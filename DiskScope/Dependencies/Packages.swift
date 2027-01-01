import Foundation
/// Package manager metadata that already exists on disk. No package manager or install script is run.
struct PackageRecord:Sendable,Identifiable{
    enum Manager:String,Sendable{case homebrew="Homebrew",conda="Conda",python="Python",node="Node.js"}
    var manager:Manager
    var name:String
    var version:String
    /// Folder holding the package, or the environment for managers that spread files over it.
    var root:Int
    var environment:Int
    var metadata:String
    var requires=[String]()
    var id:String{metadata}
    static func key(_ name:String)->String{
        name.lowercased().replacingOccurrences(of:"_",with:"-").replacingOccurrences(of:".",with:"-")
    }
}
enum PackageReader{
    private static func json(_ path:String)->[String:Any]?{
        guard let data=try? LocalReader(path:path).data(limit:16*1024*1024) else{return nil}
        return try? JSONSerialization.jsonObject(with:data) as? [String:Any]
    }
    /// Recognises a metadata file by its name and position, then reads only that file.
    static func read(_ t:Tree,_ id:Int)->PackageRecord?{
        let node=t.nodes[id],parent=node.parent
        guard node.info.regular,!node.placeholder,node.info.error==0,parent>=0 else{return nil}
        let folder=t.nodes[parent],grand=folder.parent
        if node.name=="INSTALL_RECEIPT.json",grand>0,t.nodes[grand].parent>=0,t.nodes[t.nodes[grand].parent].name=="Cellar"{
            guard let data=json(t.path(id)) else{return nil}
            let needs=(data["runtime_dependencies"] as? [[String:Any]] ?? []).compactMap{($0["full_name"] as? String).map{($0 as NSString).lastPathComponent}}
            return PackageRecord(manager:.homebrew,name:t.nodes[grand].name,version:folder.name,root:parent,environment:t.nodes[grand].parent,metadata:t.path(id),requires:needs)
        }
        if folder.name=="conda-meta",node.ext=="json",grand>=0{
            guard let data=json(t.path(id)),let name=data["name"] as? String else{return nil}
            let needs=(data["depends"] as? [String] ?? []).compactMap{$0.split(separator:" ").first.map(String.init)}
            return PackageRecord(manager:.conda,name:name,version:data["version"] as? String ?? "—",root:grand,environment:grand,metadata:t.path(id),requires:needs)
        }
        if node.name=="METADATA",folder.name.hasSuffix(".dist-info"),grand>=0{
            guard let data=try? LocalReader(t,id).data(),let text=String(data:data,encoding:.utf8) else{return nil}
            var name="",version="—",needs=[String]()
            for line in text.split(separator:"\n",omittingEmptySubsequences:false){
                if line.isEmpty || line=="\r"{break}
                let value=line.split(separator:":",maxSplits:1).last.map{$0.trimmingCharacters(in:.whitespaces)} ?? ""
                if line.hasPrefix("Name:"){name=value}
                if line.hasPrefix("Version:"){version=value}
                // Requirements behind an extra are optional and usually not installed.
                if line.hasPrefix("Requires-Dist:"),!value.contains("extra =="),!value.contains("extra=="){
                    let word=value.prefix{$0.isLetter || $0.isNumber || "-_.".contains($0)}
                    if !word.isEmpty{needs.append(String(word))}
                }
            }
            guard !name.isEmpty else{return nil}
            return PackageRecord(manager:.python,name:name,version:version,root:grand,environment:grand,metadata:t.path(id),requires:needs)
        }
        if node.name=="package.json",grand>=0{
            let scoped=folder.name.isEmpty ? false:t.nodes[grand].name.hasPrefix("@")
            let modules=scoped ? t.nodes[grand].parent:grand
            guard modules>=0,t.nodes[modules].name=="node_modules",let data=json(t.path(id)),let name=data["name"] as? String else{return nil}
            let needs=(data["dependencies"] as? [String:Any] ?? [:]).keys.sorted()
            return PackageRecord(manager:.node,name:name,version:data["version"] as? String ?? "—",root:parent,environment:modules,metadata:t.path(id),requires:needs)
        }
        return nil
    }
    /// Checks the file lists kept by Conda and pip when a shared environment contains the selected file.
    static func owns(_ package:PackageRecord,_ path:String,_ t:Tree)->Bool{
        let base=t.path(package.environment)+"/"
        guard path.hasPrefix(base) else{return false}
        let relative=String(path.dropFirst(base.count))
        switch package.manager{
        case .conda:return (json(package.metadata)?["files"] as? [String])?.contains(relative) ?? false
        case .python:
            let record=(package.metadata as NSString).deletingLastPathComponent+"/RECORD"
            guard let data=try? LocalReader(path:record).data(limit:16*1024*1024),let text=String(data:data,encoding:.utf8) else{return false}
            return text.split(separator:"\n").contains{$0.hasPrefix(relative+",") || $0.hasPrefix("\""+relative+"\",")}
        case .homebrew,.node:return path.hasPrefix(t.path(package.root)+"/")
        }
    }
}
