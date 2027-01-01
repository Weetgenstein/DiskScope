import Foundation
struct DependencyReport:Sendable{
    var architectures=[String]()
    var uses=[Reference]()
    var usedBy=[Reference]()
    var packages=[PackageRecord]()
    var limits=[String]()
    /// Dependents are known only after the scanned files were indexed.
    var indexed=false
    var broken:[Reference]{uses.filter{$0.state == .missing}}
    var isEmpty:Bool{uses.isEmpty && usedBy.isEmpty && packages.isEmpty}
}
struct DependencyGraph:Sendable{
    /// Keyed by resolved path so results survive a rescan, which renumbers the tree.
    var incoming=[String:[Reference]]()
    var broken=[Reference]()
    var packages=[PackageRecord]()
    var binaries=0,unreadable=0
    /// Libraries loaded by more than one file.
    var shared:[(path:String,users:Int)]{
        incoming.compactMap{key,value in
            let users=Set(value.filter{$0.kind != .symbolicLink}.map(\.source)).count
            return users>1 ? (key,users):nil
        }.sorted{$0.users==$1.users ? $0.path<$1.path:$0.users>$1.users}
    }
}
struct DependencyAnalyzer:Sendable{
    var control=Control()
    static var limitation:String{L("Plug-ins, scripts and libraries opened while a program runs are not listed in its file header and cannot be ruled out.","程序运行时才加载的插件、脚本和动态库不会写在文件头中，无法排除这类依赖。")}
    /// Extensions and folders that normally hold Mach-O files. Each candidate is still verified by its header.
    static func candidate(_ t:Tree,_ id:Int)->Bool{
        let n=t.nodes[id]
        guard n.info.regular,n.info.size>=28,n.info.error==0,!n.placeholder else{return false}
        if ["dylib","so","node","bundle"].contains(n.ext){return true}
        guard n.ext.isEmpty || n.name.contains(".framework") || ["bin","sbin","MacOS","Helpers","libexec"].contains(n.parent>=0 ? t.nodes[n.parent].name:"") else{return false}
        var k=n.parent,depth=0
        while k>=0 && depth<5{
            let name=t.nodes[k].name
            if ["MacOS","bin","sbin","Helpers","libexec"].contains(name) || name.hasSuffix(".framework") || name.hasSuffix(".xpc") || name.hasSuffix(".appex"){return true}
            k=t.nodes[k].parent;depth+=1
        }
        return false
    }
    /// The main program of the nearest enclosing bundle, used for @executable_path.
    static func program(for path:String)->String?{
        var folder=path
        while folder.count>1{
            if ["app","xpc","appex"].contains((folder as NSString).pathExtension){
                if let name=LocalReader.plist(folder+"/Contents/Info.plist")?["CFBundleExecutable"] as? String,!name.contains("/"){
                    return folder+"/Contents/MacOS/"+name
                }
            }
            folder=(folder as NSString).deletingLastPathComponent
        }
        return nil
    }
    static func images(_ path:String)->[MachOImage]?{
        guard let file=try? LocalReader(path:path) else{return nil}
        return try? MachO.read(file)
    }
    private struct Program{var path:String?;var rpaths:[String]}
    private static func context(_ path:String,_ images:[MachOImage])->Program{
        if images.contains(where:\.executable){return Program(path:path,rpaths:[])}
        guard let main=program(for:path),let loaded=Self.images(main) else{return Program(path:nil,rpaths:[])}
        // @loader_path inside the main program's run paths is relative to the main program.
        let base=LibraryResolver(executable:main)
        return Program(path:main,rpaths:Array(Set(loaded.flatMap(\.rpaths).compactMap{base.expand($0,loader:main)})).sorted())
    }
    private static func references(_ path:String,_ images:[MachOImage],_ program:Program)->[Reference]{
        let resolver=LibraryResolver(executable:program.path,inherited:program.rpaths)
        var seen=Set<String>(),result=[Reference]()
        for image in images{for load in image.loads{
            let item=resolver.resolve(load,in:image,at:path)
            if seen.insert(item.id).inserted{result.append(item)}
        }}
        return result
    }
    /// Dependencies of one item. Reads that file's header only, or the bundle's main program.
    static func inspect(_ t:Tree,_ id:Int,graph:DependencyGraph?=nil)->DependencyReport{
        var report=DependencyReport()
        let node=t.nodes[id],path=t.path(id)
        guard node.info.error==0,!node.placeholder,!node.excluded else{return report}
        if node.info.link{
            let to=OrphanAnalyzer.linkTarget(path)
            let ok=to.map{ds_info($0).error==0} ?? false
            report.uses=[Reference(source:path,target:to ?? "—",resolved:ok ? to:nil,kind:.symbolicLink,state:ok ? .found:.missing)]
        }else{
            var file=path
            if node.info.folder,["app","xpc","appex","framework","bundle","plugin"].contains(node.ext){
                if let name=(LocalReader.plist(path+"/Contents/Info.plist") ?? LocalReader.plist(path+"/Resources/Info.plist"))?["CFBundleExecutable"] as? String,!name.contains("/"){
                    let nested=path+"/Contents/MacOS/"+name
                    file=ds_info(nested).error==0 ? nested:URL(fileURLWithPath:path+"/"+name).resolvingSymlinksInPath().path
                }
            }
            if let images=images(file),!images.isEmpty{
                report.architectures=Array(Set(images.map(\.architecture))).sorted()
                report.uses=references(file,images,context(file,images))
                report.limits.append(limitation)
            }
            if node.info.regular && node.info.links>1{
                for i in t.nodes.indices where i != id && t.nodes[i].info.ino==node.info.ino && t.nodes[i].info.dev==node.info.dev && t.nodes[i].info.regular{
                    report.uses.append(Reference(source:path,target:t.path(i),resolved:t.path(i),kind:.hardLink,state:.found))
                }
            }
        }
        if let graph{
            report.indexed=true
            let prefix=path+"/"
            let keys=Set([path,DataVolume.name((try? canonical(path)) ?? path,in:t.root)])
            var users=keys.flatMap{graph.incoming[$0] ?? []}
            if node.info.folder{
                for (key,value) in graph.incoming where key.hasPrefix(prefix){users+=value.filter{!$0.source.hasPrefix(prefix)}}
            }
            var seen=Set<String>()
            report.usedBy=users.filter{seen.insert($0.id).inserted}.sorted{$0.source<$1.source}
            report.packages=owners(t,id,path,graph)
            for package in report.packages{
                let peers=graph.packages.filter{$0.manager==package.manager && $0.environment==package.environment}
                let key=PackageRecord.key(package.name)
                for need in package.requires{
                    let match=peers.first{PackageRecord.key($0.name)==PackageRecord.key(need)}
                    report.uses.append(Reference(source:package.name,target:need,resolved:match?.metadata,kind:.package,state:match==nil ? .unresolved:.found))
                }
                for peer in peers where peer.requires.contains(where:{PackageRecord.key($0)==key}){
                    report.usedBy.append(Reference(source:peer.name+" "+peer.version,target:package.name,resolved:peer.metadata,kind:.package,state:.found))
                }
            }
        }else{report.limits.append(L("Analyze the scanned files to find programs that use this item.","分析已扫描的文件后，才能找出使用此项的程序。"))}
        return report
    }
    private static func owners(_ t:Tree,_ id:Int,_ path:String,_ graph:DependencyGraph)->[PackageRecord]{
        let trail=Set(t.trail(id))
        let close=graph.packages.filter{($0.manager == .homebrew || $0.manager == .node) && trail.contains($0.root)}.max{$0.root<$1.root}
        if let close{return [close]}
        guard !t.nodes[id].info.folder else{return []}
        return Array(graph.packages.filter{($0.manager == .conda || $0.manager == .python) && trail.contains($0.environment) && PackageReader.owns($0,path,t)}.prefix(2))
    }
    static func canonical(_ path:String)throws->String{
        guard let real=realpath(path,nil) else{throw FileReadError.unavailable}
        defer{free(real)};return String(cString:real)
    }
    /// Indexes every Mach-O file, link and package below a folder. Reads headers and metadata files only.
    func index(_ t:Tree,under:Int=0,progress:(Int,Int)->Void={_,_ in})throws->DependencyGraph{
        var graph=DependencyGraph(),stack=[under],files=[Int](),links=[Int]()
        while let i=stack.popLast(){
            guard control.ready() else{throw ScanFailure.cancelled}
            let n=t.nodes[i]
            if n.placeholder || n.excluded || n.info.error != 0{continue}
            if n.info.folder{stack+=t.children(i);continue}
            if n.info.link{links.append(i);continue}
            if let package=PackageReader.read(t,i){graph.packages.append(package)}
            else if Self.candidate(t,i){files.append(i)}
        }
        var programs=[String:Program](),seen=Set<UInt64>()
        func add(_ r:Reference){
            if r.state == .missing{graph.broken.append(r)}
            guard let to=r.resolved,r.state == .found else{return}
            // Symbolic links such as Current in frameworks lead to the same file.
            graph.incoming[DataVolume.name((try? Self.canonical(to)) ?? to,in:t.root),default:[]].append(r)
        }
        for (n,i) in files.enumerated(){
            guard control.ready() else{throw ScanFailure.cancelled}
            if n%64==0{progress(n,files.count)}
            guard t.nodes[i].info.links<2 || seen.insert(t.nodes[i].info.ino).inserted else{continue}
            let path=t.path(i)
            guard let images=Self.images(path) else{graph.unreadable+=1;continue}
            guard !images.isEmpty else{continue}
            graph.binaries+=1
            let program:Program
            if images.contains(where:\.executable){program=Program(path:path,rpaths:[])}
            else{
                // Libraries in one folder share the enclosing program.
                let folder=(path as NSString).deletingLastPathComponent
                if let known=programs[folder]{program=known}else{program=Self.context(path,images);programs[folder]=program}
            }
            for r in Self.references(path,images,program){add(r)}
        }
        for i in links{
            guard control.ready() else{throw ScanFailure.cancelled}
            let path=t.path(i)
            guard let to=OrphanAnalyzer.linkTarget(path) else{continue}
            let ok=ds_info(to).error
            if ok==0{add(Reference(source:path,target:to,resolved:to,kind:.symbolicLink,state:.found))}
            else if ok==ENOENT{add(Reference(source:path,target:to,kind:.symbolicLink,state:OrphanAnalyzer.missing(t,to) ? .missing:.unresolved))}
        }
        progress(files.count,files.count)
        graph.broken.sort{$0.source==$1.source ? $0.target<$1.target:$0.source<$1.source}
        return graph
    }
}
