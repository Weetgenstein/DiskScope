import Foundation
struct Orphan:Identifiable,Sendable{
    let id:Int
    let reason:String
    let owner:String
    let evidence:[String]
    let confidence:Confidence
    let impact:String
    let regenerable:Bool
    var advice:String{
        if regenerable{return L("Check installations on other drives first. Rebuilding caches may require downloading resources.","请先核对其他卷中的安装位置。重建缓存可能需要重新下载资源。")}
        return L("Keep until ownership, backups and dependencies are verified.","核实归属、备份和依赖前请保留。")
    }
}
struct OrphanAnalyzer:Sendable{
    var control=Control()
    static func linkTarget(_ path:String)->String?{
        guard let dest=try? FileManager.default.destinationOfSymbolicLink(atPath:path) else{return nil}
        let full=dest.hasPrefix("/") ? dest : (path as NSString).deletingLastPathComponent+"/"+dest
        return lexicalPath(full)
    }
    static func missing(_ t:Tree,_ path:String)->Bool{
        guard path.hasPrefix("/"),!path.hasPrefix("/Volumes/") || t.root.hasPrefix("/Volumes/") else{return false}
        // Folders such as /var are links. The scan only knows their real location.
        let folder=(path as NSString).deletingLastPathComponent
        let parent=(try? DependencyAnalyzer.canonical(folder)) ?? folder
        if let k=t.lookup(parent),t.nodes[k].info.folder,!t.nodes[k].partial,!t.nodes[k].excluded {
            return t.lookup(parent+"/"+(path as NSString).lastPathComponent)==nil && ds_info(path).error==ENOENT
        }
        return false
    }
    static let knownOrphans=["company.thebrowser.browser":"Arc","company.thebrowser.dia":"Dia","arc":"Arc","dia":"Dia","com.valvesoftware.steam":"Steam","steam":"Steam","claude":"Claude","com.anthropic.claudefordesktop":"Claude"]
    func analyze(_ t:Tree,_ apps:AppAnalysis,installed:InstalledApps=InstalledApps(),now:Date=Date())throws->[Orphan]{
        var result=[Orphan]()
        let ids=Set(apps.apps.map{$0.bundleID.lowercased()}),names=Set(apps.apps.map{$0.name.lowercased()})
        let possible=L("Other volumes, custom locations or another version may still use it.","其他磁盘、自定义安装位置或其他版本仍可能使用它。")
        let personal=L("May contain personal data, profiles, bookmarks, saved games, chat or trading settings. Loss may be permanent.","可能含个人资料、书签、游戏存档、聊天记录或交易设置，遗失后可能无法恢复。")
        let unknown=L("Unknown","未知")
        var containers=[Int]()
        for i in t.nodes.indices.dropFirst() where t.nodes[i].info.folder && t.nodes[t.nodes[i].parent].name=="Containers" {containers.append(i)}
        for i in t.nodes.indices.dropFirst(){
            if i%128==0 && !control.ready(){throw ScanFailure.cancelled}
            let n=t.nodes[i]
            if n.info.error != 0 || n.partial || n.placeholder || n.excluded{continue}
            if n.info.link {
                let p=t.path(i)
                if let to=Self.linkTarget(p),Self.missing(t,to){
                    result.append(Orphan(id:i,reason:L("Broken symbolic link","失效符号链接"),owner:unknown,evidence:[L("No target in a readable scanned directory","已扫描的可读目录中没有目标"),to],confidence:.confirmed,impact:L("Programs may expect this link to be restored.","程序可能需要恢复此链接。"),regenerable:false))
                }
                continue
            }
            let age=now.timeIntervalSince(n.modifiedDate)/86400
            if n.info.regular && age>90 {
                let parent=t.nodes[n.parent].name.lowercased()
                let installer=["dmg","pkg","mpkg"].contains(n.ext) && ["downloads","updates","installers","update","updater","pending"].contains(parent) || n.ext=="zip" && ["updates","update","updater","pending"].contains(parent)
                let temp=["tmp","temp","part"].contains(n.ext) && ["tmp","temp","caches"].contains(parent)
                if installer || temp {
                    result.append(Orphan(id:i,reason:installer ? L("Older installer","旧安装包"):L("Old temporary file","旧临时文件"),owner:unknown,evidence:[parent,"."+n.ext,L("Over 90 days old","超过 90 天未修改")],confidence:.possible,impact:possible,regenerable:false))
                    continue
                }
            }
            if n.info.folder && ["versions","runtimes"].contains(n.name.lowercased()){
                // Several installed versions of one runtime. The newest is never listed.
                let versions=t.children(i).filter{t.nodes[$0].info.folder && Self.version(t.nodes[$0].name) != nil}
                    .sorted{(Self.version(t.nodes[$0].name) ?? []).lexicographicallyPrecedes(Self.version(t.nodes[$1].name) ?? [])}
                for k in versions.dropLast() where !t.trail(i).contains(where:{t.nodes[$0].ext=="framework"}){
                    let newest=versions.last.map{t.nodes[$0].name} ?? ""
                    result.append(Orphan(id:k,reason:L("Older runtime version","旧版运行环境"),owner:t.nodes[max(0,n.parent)].name,evidence:[L("A newer version is next to it","同目录中有更新版本")+" · "+newest],confidence:.possible,impact:L("A project or app may require exactly this version.","某个项目或应用可能必须使用此版本。"),regenerable:false))
                }
            }
            guard let role=ApplicationAnalyzer.libraryRole(t,i) else{continue}
            let path=t.path(i)
            if role == .launch{
                guard let meta=LocalReader.plist(path),let target=ApplicationAnalyzer.program(meta),Self.missing(t,target) else{continue}
                result.append(Orphan(id:i,reason:L("Invalid launch item","失效启动项"),owner:meta["Label"] as? String ?? unknown,evidence:["Program · "+target,L("Executable not found","未找到指定可执行文件")],confidence:.probable,impact:L("Removing the registration may affect future app launches.","移除注册信息可能影响后续启动。"),regenerable:false))
                continue
            }
            let key=n.name.lowercased()
            if role == .support && key.contains("ggpcom") || role == .support && key=="ggpoker" {
                let source=Set(t.children(i).map{t.nodes[$0].name})
                for c in containers where t.nodes[c].name.lowercased().contains("ggpcom") {
                    guard let dest=t.lookup(t.path(c)+"/Data/Library/Application Support/"+n.name) else{continue}
                    let overlap=source.intersection(t.children(dest).map{t.nodes[$0].name})
                    guard !overlap.isEmpty else{continue}
                    let paths=Self.migrationPaths(t,i,dest,c)
                    let bundle=t.nodes[c].name
                    let config=paths.contains(t.path(dest))
                    let identified=ids.contains(bundle.lowercased()) || ApplicationAnalyzer.container(t.path(c))==bundle
                    var evidence=["Container · "+bundle,L("Shared child names","重合子项目")+" · "+overlap.sorted().prefix(5).joined(separator:", ")]
                    if config{evidence.append(L("Configuration points to new location","配置路径指向新目录"))}
                    if identified{evidence.append(L("Bundle identifier matches","应用标识匹配"))}
                    if n.modifiedDate<t.nodes[dest].modifiedDate{evidence.append(L("Container updated more recently","容器更新较晚"))}
                    result.append(Orphan(id:i,reason:L("Possible migration remnant","可能的迁移残留"),owner:"GGPoker",evidence:evidence,confidence:config && identified ? .probable:.possible,impact:personal,regenerable:false))
                    break
                }
                continue
            }
            guard apps.owners[i]==nil else{continue}
            let identifier=ApplicationAnalyzer.container(path) ?? (n.name as NSString).deletingPathExtensionIfPlist
            let lower=identifier.lowercased(),known=Self.knownOrphans[lower]
            if ids.contains(lower) || names.contains(lower) || names.contains((known ?? "").lowercased()){continue}
            // Helpers of scanned apps and anything installed elsewhere still have an owner.
            if ids.contains(where:{lower.hasPrefix($0+".") || lower.hasSuffix("."+$0)}) || installed.named(known ?? identifier){continue}
            let match=installed.match(identifier)
            switch match{
            case .system,.installed:continue
            default:break
            }
            if let known,Self.knownOrphans.contains(where:{$0.value==known && $0.key.contains(".") && installed.registered($0.key)}){continue}
            let identifierLike=lower.split(separator:".").count>=3 && !lower.contains(" ")
            guard identifierLike || known != nil || role == .plugin else{continue}
            let cache=role == .cache
            let title=cache ? L("Unmatched cache","未匹配的缓存"):role == .plugin ? L("Plug-in without matched owner","未匹配归属的插件"):L("Unmatched app data","未匹配的应用数据")
            var evidence=[t.nodes[n.parent].name,L("No matching bundle in the scanned scope","扫描范围内未找到匹配的应用包")]
            if identifierLike{evidence.append("ID · "+identifier)}
            if !installed.entries.isEmpty{evidence.append(L("Not installed in the Applications folders or registered with macOS","未安装在应用程序文件夹，系统也没有登记"))}
            if case .sameVendor(let name)=match{evidence.append(L("Another app from this vendor is installed","已安装同一厂商的其他应用")+" · "+name)}
            if let known{evidence.append(L("Known location pattern","已知目录模式")+" · "+known)}
            let personalData=n.info.folder && (t.children(i).contains{StorageRole.classify(t.nodes[$0],default:.support) == .user} || cache && t.holdsPersonalData(i))
            if personalData{
                evidence.append(L("Profile or database detected","发现个人资料或数据库"))
            }
            result.append(Orphan(id:i,reason:title,owner:known ?? identifier,evidence:evidence,confidence:.possible,impact:cache && !personalData ? possible:personal,regenerable:cache && !personalData))
        }
        return result.sorted{t.nodes[$0.id].allocated>t.nodes[$1.id].allocated}
    }
    /// Numbers of a name such as 3.11.4 or v20.1.0.
    static func version(_ name:String)->[Int]?{
        let parts=(name.hasPrefix("v") ? String(name.dropFirst()):name).split(separator:".",omittingEmptySubsequences:false).map{Int($0)}
        return parts.count>1 && !parts.contains(nil) ? parts.compactMap{$0}:nil
    }
    static func migrationPaths(_ t:Tree,_ source:Int,_ dest:Int,_ container:Int)->[String]{
        var refs=[String]()
        for i in [source,dest,container]{
            for child in t.children(i) where t.nodes[child].ext=="plist" {refs+=ApplicationAnalyzer.configPaths(t.path(child))}
        }
        return refs
    }
}
private extension NSString{
    var deletingPathExtensionIfPlist:String{pathExtension=="plist" ? deletingPathExtension:self as String}
}
func lexicalPath(_ raw:String)->String {
    var parts=[Substring]()
    // Bytes, as the file system sees them. This is also much faster than comparing characters.
    for piece in raw.utf8.split(separator:47){
        let part=Substring(piece)
        switch part {
        case ".":continue
        case "..":if !parts.isEmpty{parts.removeLast()}
        default:parts.append(part)
        }
    }
    return "/"+parts.joined(separator:"/")
}
