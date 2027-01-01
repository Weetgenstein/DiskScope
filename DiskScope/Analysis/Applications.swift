import Foundation

struct ApplicationAnalyzer:Sendable{
    var control=Control()
    static let libraries:[String:StorageRole]=[
        "Application Support":.support,"Caches":.cache,"Containers":.user,"Group Containers":.shared,
        "Preferences":.preferences,"Logs":.logs,"HTTPStorages":.cache,"WebKit":.user,
        "LaunchAgents":.launch,"LaunchDaemons":.launch,"Saved Application State":.user,
        "Internet Plug-Ins":.plugin,"Plug-Ins":.plugin,"Frameworks":.runtime]
    static let known:[String:Set<String>]=[
        "com.valvesoftware.steam":["steam"],"com.anthropic.claudefordesktop":["claude"],
        "company.thebrowser.browser":["arc"],"company.thebrowser.dia":["dia"],
        "com.ggnetwork.desktop.launcher.live.ggpcom":["com.nsuslab.ncf.launcher.live.ggpcom","ggpoker"],
        "com.microsoft.word":["microsoft word"],"com.microsoft.excel":["microsoft excel"]]
    static func container(_ path:String)->String?{
        let metadata=LocalReader.plist(path+"/.com.apple.containermanagerd.metadata.plist")
        return metadata?["MCMMetadataIdentifier"] as? String
    }
    static func configPaths(_ path:String)->[String]{
        guard let p=LocalReader.plist(path) else{return []}
        let values=p.values.compactMap{$0 as? String}
        return values.filter{$0.hasPrefix("/") || $0.hasPrefix("~/")}.map{($0 as NSString).expandingTildeInPath}
    }
    static func program(_ p:[String:Any])->String? {
        (p["Program"] as? String) ?? (p["ProgramArguments"] as? [String])?.first
    }
    static func libraryRole(_ t:Tree,_ i:Int)->StorageRole?{
        let parent=t.nodes[i].parent
        guard parent>=0,let role=libraries[t.nodes[parent].name] else{return nil}
        let grand=t.nodes[parent].parent
        guard grand<0 || t.nodes[grand].name=="Library" || parent==0 else{return nil}
        return role
    }
    static func bundle(_ t:Tree,_ i:Int)->AppRecord?{
        let path=t.path(i)
        guard let info=LocalReader.plist(path+"/Contents/Info.plist") ?? LocalReader.plist(path+"/Info.plist"),
            let identifier=info["CFBundleIdentifier"] as? String,!identifier.isEmpty else{return nil}
        let name=info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? (t.nodes[i].name as NSString).deletingPathExtension
        let version=info["CFBundleShortVersionString"] as? String ?? info["CFBundleVersion"] as? String ?? "—"
        let signed=SigningInfo.read(path)
        var proof=["CFBundleIdentifier = "+identifier]
        if !signed.identifier.isEmpty{proof.append("CodeDirectory = "+signed.identifier)}
        if !signed.team.isEmpty{proof.append("Team ID = "+signed.team)}
        var app=AppRecord(id:i,name:name,bundleID:identifier,version:version,developer:signed.developer,team:signed.team,appGroups:signed.groups)
        app.roots=[Association(id:i,role:.bundle,confidence:.confirmed,evidence:proof)]
        return app
    }
    func analyze(_ t:Tree,installed:InstalledApps=InstalledApps())throws->AppAnalysis{
        var apps=[AppRecord](),byID=[String:[Int]](),byGroup=[String:[Int]](),candidate=[Int](),receipts=[String:String]()
        var stack=[0]
        while let i=stack.popLast(){
            guard control.ready() else{throw ScanFailure.cancelled}
            let a=t.nodes[i]
            if a.placeholder || a.excluded || a.info.error != 0 {continue}
            if a.info.folder && a.name.hasSuffix(".app"),let app=Self.bundle(t,i){
                let k=apps.count;apps.append(app)
                byID[app.bundleID.lowercased(),default:[]].append(k)
                for group in app.appGroups {byGroup[group.lowercased(),default:[]].append(k)}
                continue
            }
            if Self.libraryRole(t,i) != nil {candidate.append(i)}
            if a.name=="receipts" && a.info.folder && t.path(i).hasSuffix("/var/db/receipts"){
                for child in t.children(i) where t.nodes[child].name.hasSuffix(".plist"){
                    if let plist=LocalReader.plist(t.path(child)),let key=plist["PackageIdentifier"] as? String {receipts[key.lowercased()]=t.nodes[child].name}
                }
                continue
            }
            if a.info.folder {stack+=t.children(i)}
        }
        for entry in installed.entries where t.lookup(entry.path)==nil{
            let k=apps.count
            apps.append(AppRecord(id:-2-k,name:entry.name,bundleID:entry.bundleID,version:entry.version,developer:entry.developer,team:entry.team,appGroups:entry.groups,outside:entry.path))
            byID[entry.bundleID.lowercased(),default:[]].append(k)
            for group in entry.groups{byGroup[group.lowercased(),default:[]].append(k)}
        }
        var attachments=[Int:[Int:Association]]()
        func attach(_ i:Int,_ k:Int,_ role:StorageRole,_ confidence:Confidence,_ proof:String){
            var value=attachments[k]?[i] ?? Association(id:i,role:role,confidence:confidence,evidence:[])
            value.confidence=max(value.confidence,confidence)
            if !value.evidence.contains(proof){value.evidence.append(proof)}
            attachments[k,default:[:]][i]=value
        }
        var paths=[String:[Int]]()
        for (k,app) in apps.enumerated() {
            if app.outside==nil,let receipt=receipts[app.bundleID.lowercased()]{apps[k].roots[0].evidence.append("PackageIdentifier · "+receipt)}
            if let names=Self.known[app.bundleID.lowercased()]{for n in names{paths[n,default:[]].append(k)}}
        }
        for i in candidate {
            guard control.ready() else{throw ScanFailure.cancelled}
            let a=t.nodes[i],path=t.path(i)
            guard let role=Self.libraryRole(t,i) else{continue}
            var key=a.name.lowercased()
            for suffix in [".plist",".savedstate",".log",".binarycookies"] where key.hasSuffix(suffix){key.removeLast(suffix.count)}
            for k in byID[key] ?? []{
                attach(i,k,role,.probable,L("Exact bundle ID in Library domain","Library 域中的完整包标识")+" · "+key)
                if role == .preferences{
                    for target in Self.configPaths(path){
                        if let linked=t.lookup(target),linked>0,linked != i,apps[k].outside != nil || !t.below(apps[k].id,linked){
                            attach(linked,k,.support,.possible,L("Path referenced by preferences","偏好设置引用的路径")+" · "+a.name)
                        }
                    }
                }
            }
            if a.info.folder && (role == .user || role == .shared) {
                if let identifier=Self.container(path){
                    for k in byID[identifier.lowercased()] ?? []{attach(i,k,role,.confirmed,"MCMMetadataIdentifier = "+identifier)}
                }
            }
            for k in byGroup[key] ?? []{attach(i,k,.shared,.confirmed,"com.apple.security.application-groups · "+key)}
            if role == .support || role == .cache || role == .logs {
                for k in paths[key] ?? []{attach(i,k,role,.probable,L("Known location for bundle","已知应用目录规则")+" · "+apps[k].bundleID+" / "+a.name)}
            }
            if role == .launch,let meta=LocalReader.plist(path),let exec=Self.program(meta) {
                let short=DataVolume.short(exec)
                for (k,app) in apps.enumerated() where short.hasPrefix(DataVolume.short(app.outside ?? t.path(app.id))+"/"){
                    attach(i,k,role,.confirmed,"Program · "+exec)
                }
            }
        }
        var counts=[Int:Int]()
        for k in apps.indices{
            let links=attachments[k] ?? [:]
            let own=apps[k].outside==nil ? [apps[k].id]:[]
            let strong=t.normalized(links.filter{$0.value.confidence >= .probable}.map(\.key)+own)
            // A weak hint inside confirmed data adds nothing. One around it, such as a path to the whole Library, is too broad.
            let weak=t.normalized(links.filter{$0.value.confidence < .probable}.map(\.key)).filter{i in !strong.contains{t.below(i,$0) || t.below($0,i)}}
            for i in (strong+weak).sorted() where i != apps[k].id{
                if let v=links[i] {apps[k].roots.append(v);counts[i,default:0]+=1}
            }
        }
        apps.removeAll{$0.outside != nil && $0.roots.isEmpty}
        var global=Set<Int>(),shared=Set<Int>()
        for k in apps.indices{
            var app=apps[k]
            var classified=Set<UInt64>()
            var cleanable:Int64=0,links=[UInt64:Int]()
            for j in app.roots.indices{
                let root=app.roots[j].id
                if counts[root,default:0]>1 || app.roots[j].role == .shared {
                    app.roots[j].shared=true;shared.insert(root)
                }
                if app.roots[j].confidence<Confidence.probable {continue}
                global.insert(root)
                let role=app.roots[j].shared ? StorageRole.shared:app.roots[j].role
                var pending=[(root,role)]
                while let (i,inherited)=pending.popLast() {
                    if i%1024==0 && !control.ready(){throw ScanFailure.cancelled}
                    let n=t.nodes[i]
                    let category:StorageRole
                    if inherited == .bundle || inherited == .shared || i==root {category=inherited}
                    else{category=StorageRole.classify(n,default:inherited)}
                    // Only what is shown as cache counts, and a file with several links only if all of them are here.
                    if category == .cache && !n.info.folder{
                        if n.info.links>1{
                            links[n.info.ino,default:0]+=1
                            if links[n.info.ino]==Int(n.info.links){cleanable=Tree.addSize(cleanable,n.allocated)}
                        }else{cleanable=Tree.addSize(cleanable,n.possible)}
                    }
                    if n.info.folder{for j in t.children(i){pending.append((j,category))}}
                    else if n.info.links<=1 || classified.insert(n.info.ino).inserted{
                        app.breakdown[category]=Tree.addSize(app.breakdown[category,default:0],n.allocated)
                    }
                }
            }
            let totals=t.totals(app.roots.filter{$0.confidence >= .probable}.map(\.id))
            app.total=totals.disk;app.incomplete=totals.missing
            app.cleanable=cleanable
            apps[k]=app
        }
        apps.sort{$0.total==$1.total ? $0.name<$1.name:$0.total>$1.total}
        var owners=[Int:[Int]]()
        for (k,app) in apps.enumerated(){for a in app.roots{owners[a.id,default:[]].append(k)}}
        return AppAnalysis(apps:apps,owners:owners,global:t.totals(Array(global)).disk,shared:shared)
    }
}
