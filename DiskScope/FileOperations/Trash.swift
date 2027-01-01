import Foundation

struct SafetyError: LocalizedError,Sendable {
    var message:String
    init(_ message:String){self.message=message}
    var errorDescription:String? {message}
}

struct TrashPlan:Sendable {
    struct Target:Sendable,Identifiable {
        var id:Int
        var path:String
        var risks:[String]
    }
    var targets:[Target]
    var totals:Totals
    var tree:Tree
    var shared:Set<Int>
    var running:[String]
    var privateDirectory:String
    /// Extra warnings from analyses, such as known dependents. Keyed by item.
    var notes=[Int:[String]]()
    /// Analysis results the selection is based on.
    var claims=[Claim]()
    /// Moving one hard link gives the whole file a new change date. Its other links are then compared with this state.
    private var relinked=[UInt64:DSInfo]()
    private init(_ tree:Tree,_ totals:Totals,shared:Set<Int>,running:[String],privateDirectory:String,notes:[Int:[String]],claims:[Claim]){
        targets=[];self.tree=tree;self.totals=totals;self.shared=shared;self.running=running;self.privateDirectory=privateDirectory;self.notes=notes;self.claims=claims
    }
    struct Outcome:Sendable {
        var moved:[String]=[]
        var failed:[String]=[]
    }
    static func prepare(_ t:Tree,_ selection:[Int],shared:Set<Int>=[],running:[String]=[],privateDirectory:String="",notes:[Int:[String]]=[:],claims:[Claim]=[]) throws->TrashPlan {
        guard !selection.isEmpty,selection.allSatisfy({t.nodes.indices.contains($0) && $0>0}) else{throw SafetyError(L("Choose a scanned item below the root.","请选择扫描根目录下的项目。"))}
        let ids=t.normalized(selection)
        var plan=TrashPlan(t,t.totals(ids),shared:shared,running:running,privateDirectory:privateDirectory,notes:notes,claims:claims)
        try plan.checkClaims()
        for id in ids {plan.targets.append(try plan.check(id))}
        return plan
    }
    static func protected(_ path:String)->Bool{
        let p=DataVolume.short(path)
        let home=FileManager.default.homeDirectoryForCurrentUser.path
        let reserved=["/","/Applications","/Users","/Volumes","/Library","/private","/private/var","/private/tmp",home,home+"/Library",home+"/Desktop",home+"/Documents",home+"/Downloads",home+"/Pictures",home+"/Movies",home+"/Music"]
        if reserved.contains(p) || !p.hasPrefix("/") || p.split(separator:"/").count<2 {return true}
        if p.split(separator:"/").contains(where:{["..",".",".Trash",".Trashes"].contains($0)}) {return true}
        return ["/System","/usr","/bin","/sbin","/dev","/cores","/private/etc","/private/var/db","/private/var/root","/private/var/vm","/Library/Apple","/Library/Extensions"].contains(where:{p==$0 || p.hasPrefix($0+"/")})
    }
    private func checkClaims()throws{
        guard claims.allSatisfy(\.holds) else{throw SafetyError(L("These items changed since the analysis. Refresh it first.","分析后，这些项目有变化，请先刷新分析。"))}
    }
    private func known(_ id:Int)->DSInfo{let i=tree.nodes[id].info;return relinked[i.ino] ?? i}
    /// Accepts the new change date of a file whose link was just moved, if nothing else about it is different.
    private mutating func follow(_ old:DSInfo,_ rest:ArraySlice<Target>){
        guard old.regular,old.links>1 else{return}
        for target in rest{
            for i in tree.descendants(target.id) where tree.nodes[i].info.ino==old.ino{
                var now=ds_info(tree.path(i));let changed=now.changed
                now.changed=old.changed
                if changed>=old.changed,now.size==old.size,now.links==old.links,old.same(now){now.changed=changed;relinked[old.ino]=now}
                return
            }
        }
    }
    func check(_ id:Int)throws->Target{
        let path=tree.path(id),here=DataVolume.short(path)
        // True when one location is the other or lies inside it, under either name of the data volume.
        func overlaps(_ other:String)->Bool{
            let other=DataVolume.short(other)
            return here==other || here.hasPrefix(other+"/") || other.hasPrefix(here+"/")
        }
        if Self.protected(path) || !privateDirectory.isEmpty && overlaps(privateDirectory) {
            throw SafetyError(L("Protected system or application location.","系统或应用保护位置。")+" "+path)
        }
        let a=tree.nodes[id]
        if running.contains(where:overlaps) {
            throw SafetyError(L("Part of a running app. Quit it first.","项目属于正在运行的应用，请先退出应用。")+" "+path)
        }
        let changed=L("The item changed or cannot be verified. Rescan first.","项目已变化或无法验证，请先重新扫描。")
        let parent=(path as NSString).deletingLastPathComponent
        let fd=ds_open_folder(parent)
        guard fd>=0 else{throw SafetyError(changed+" "+parent)}
        defer{close(fd)}
        var s=stat()
        let expectedParent=tree.nodes[a.parent].info
        guard fstat(fd,&s)==0,s.st_ino==expectedParent.ino,s.st_dev==expectedParent.dev else{throw SafetyError(changed+" "+parent)}
        var risk=Set<String>()
        if a.info.link{risk.insert(L("Only the symbolic link is targeted.","仅移动符号链接本身。"))}
        if a.info.folder {risk.insert(L("Includes all contents, possibly personal data. Open files inside cannot always be detected.","包括全部内容，可能含个人数据。无法保证发现目录中所有打开的文件。"))}
        var stack=[id]
        while let i=stack.popLast(){
            let n=tree.nodes[i],p=tree.path(i)
            if let extra=notes[i]{risk.formUnion(extra)}
            guard !n.partial,!n.placeholder,!n.excluded,n.info.error==0,known(i).same(ds_info(p)) else{throw SafetyError(changed+" "+p)}
            if n.info.folder {stack+=tree.children(i)}
            if shared.contains(i) || n.info.regular && n.info.links>1 || ["dylib","framework","so","bundle","plugin","kext","jar"].contains(n.ext) {
                risk.insert(L("Potential shared component. Other programs or paths may depend on it.","可能为共享组件，其他软件或路径可能依赖它。"))
            }
            if ["sqlite","db","sqlite3","photoslibrary","keychain-db","pvm","img"].contains(n.ext) || ["Application Support","Containers","Group Containers","Preferences"].contains(n.name){
                risk.insert(L("May contain accounts, databases, settings or virtual machines.","可能包含账户、数据库、设置或虚拟机。"))
            }
        }
        if !a.info.link {
            let busy=ds_busy(path)
            if busy>0{throw SafetyError(L("In use by a process. Close it before moving.","有进程正在使用该项目，请先关闭。")+" "+path)}
            if busy<0{risk.insert(L("Could not verify open handles.","无法确认文件打开情况。"))}
        }
        if path.contains("/Users/") && !path.contains("/Caches/") {
            risk.insert(L("May contain personal data. Check the full path.","可能包含个人数据，请核对完整路径。"))
        }
        if path.contains(".app/") || path.contains("/Library/") || path.contains("/envs/"){
            risk.insert(L("Moving this item may break an app or its environment.","移动此项可能导致应用或运行环境失效。"))
        }
        return Target(id:id,path:path,risks:risk.sorted())
    }
    // Only the confirmation action in the UI can call this method. Stop at the first failure.
    func executeAfterConfirmation(running:[String],move:(URL)throws->Void={try FileManager.default.trashItem(at:$0,resultingItemURL:nil)}) -> Outcome{
        var result=Outcome()
        var fresh=self;fresh.running=running
        do{
            func verify(_ target:Target)throws{
                let now=try fresh.check(target.id)
                guard now.path==target.path,now.risks==target.risks else{throw SafetyError(L("The risk assessment changed. Review the selection again.","风险发生变化，请重新核对选区。"))}
            }
            // Nothing is moved unless every item passes.
            try fresh.checkClaims()
            for target in targets{try verify(target)}
            for (n,target) in targets.enumerated(){
                // Checking and moving the other items took time, so the contents are checked again.
                if targets.count>1{try verify(target)}
                let before=fresh.known(target.id)
                let path=target.path
                let here=ds_info(path)
                guard tree.path(target.id)==path,before.same(here) else{throw SafetyError(L("Changed before moving","移动前项目发生变化")+" "+path)}
                try move(URL(fileURLWithPath:path,isDirectory:before.folder))
                result.moved.append(path)
                fresh.follow(here,targets.dropFirst(n+1))
            }
        }catch{
            result.failed=targets.dropFirst(result.moved.count).map(\.path)
            result.failed.insert(error.localizedDescription,at:0)
        }
        return result
    }
}
