import AppKit
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers
extension Workspace {
    var urls:[URL]{selected.map{URL(fileURLWithPath:tree.path($0),isDirectory:tree.nodes[$0].info.folder)}}
    func open(_ id:Int) {
        guard tree.nodes.indices.contains(id) else{return}
        let a=tree.nodes[id]
        if a.placeholder || a.info.error != 0 {revealError(a.status ?? L("Unavailable","不可用"));return}
        let url=URL(fileURLWithPath:tree.path(id),isDirectory:a.info.folder)
        NSWorkspace.shared.open(url,configuration:NSWorkspace.OpenConfiguration()){[weak self] _,error in
            if let error{Task{ @MainActor in self?.revealError(error.localizedDescription)}}
        }
    }
    func reveal(){
        let files=urls
        if !files.isEmpty{NSWorkspace.shared.activateFileViewerSelecting(files)}
    }
    func preview(){
        guard let i=selected.first,!tree.nodes[i].placeholder,tree.nodes[i].info.error==0 else{return}
        previewURL=previewURL==nil ? urls.first:nil
    }
    func copyPaths(_ files:Bool=false){
        guard selectionAllowed else{return}
        let p=NSPasteboard.general
        p.clearContents()
        if files{p.writeObjects(urls as [NSURL])}
        else {p.setString(selected.map{tree.path($0)}.joined(separator:"\n"),forType:.string)}
    }
    var runningApps:[String] {NSWorkspace.shared.runningApplications.compactMap{$0.bundleURL?.path}}
    func trash(){
        guard canTrash else{return}
        let t=tree,ids=selected,g=generation,apps=runningApps,privatePath=cache.folder.path
        let owners=analysis.applications,copies=analysis.duplicates,graph=analysis.graph
        // Items removed from a list of results must still be what that list says.
        let claims=RemovalNotes.claims(ids.map{t.path($0)},duplicates:panel == .duplicates ? copies:nil,leftovers:panel == .leftovers ? analysis.leftovers:nil)
        busy = .check
        Task.detached(priority:.userInitiated){[weak self] in
            do {
                let known=RemovalNotes.collect(t,ids,apps:owners,duplicates:copies,graph:graph)
                let plan=try TrashPlan.prepare(t,ids,shared:known.shared,running:apps,privateDirectory:privatePath,notes:known.notes,claims:claims)
                await self?.showPlan(plan,g)
            }catch{await self?.trashError(error.localizedDescription,g)}
        }
    }
    func trashError(_ message:String,_ g:Int){
        guard generation==g else{return}
        busy=nil;revealError(message)
    }
    func showPlan(_ plan:TrashPlan,_ g:Int){
        guard generation==g else{return}
        busy=nil;trashPlan=plan
    }
    func confirmTrash(){
        guard let plan=trashPlan else{return}
        trashPlan=nil;busy = .check
        let apps=runningApps,root=scanRoot,g=generation
        Task.detached(priority:.userInitiated){[weak self] in
            let outcome=plan.executeAfterConfirmation(running:apps)
            // The system numbers its change reports a moment later. Without the pause this removal would be noted as an unread change.
            try? await Task.sleep(for:.milliseconds(500))
            await self?.trashResult(outcome,plan.targets.map(\.path),root,g)
        }
    }
    func trashResult(_ result:TrashPlan.Outcome,_ paths:[String],_ root:String,_ g:Int){
        // Another location may have been opened in the meantime.
        if generation==g{busy=nil}
        let title=L("Moved to Trash","已移至废纸篓")+" · \(result.moved.count)"
        var message=result.moved.joined(separator:"\n")
        if !result.failed.isEmpty {message+="\n"+L("Stopped. Not moved","操作停止，未移动")+"\n"+result.failed.joined(separator:"\n")}
        notice=Notice(title:title,message:message)
        refresh(paths,in:root)
    }
    func permissionSettings(){
        if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"){NSWorkspace.shared.open(url)}
    }
    func fileMenu()->NSMenu {
        let menu=NSMenu()
        guard selectionAllowed else{return menu}
        let i=focus,path=tree.path(i)
        func item(_ name:String,_ symbol:String,_ action:@escaping @MainActor ()->Void) {
            let m=ActionItem(name,symbol,action)
            menu.addItem(m)
        }
        if resultsMode{item(L("Show in Columns","在多栏中显示"),"rectangle.split.3x1"){[weak self] in self?.locate(path:path)}}
        if selected.count==1,let url=urls.first,!tree.nodes[i].placeholder{
            item(L("Open","打开"),"arrow.up.forward.app"){[weak self] in if let self,let k=self.tree.lookup(path){self.open(k)}}
            let apps=cachedOnly ? NSWorkspace.shared.urlsForApplications(toOpen:tree.nodes[i].info.folder ? .folder:UTType(filenameExtension:tree.nodes[i].ext) ?? .data):NSWorkspace.shared.urlsForApplications(toOpen:url)
            if !apps.isEmpty {
                let openWith=NSMenuItem(title:L("Open With","打开方式"),action:nil,keyEquivalent:"")
                let sub=NSMenu()
                for app in apps{
                    let action=ActionItem(app.deletingPathExtension().lastPathComponent,"app"){
                        NSWorkspace.shared.open([url],withApplicationAt:app,configuration:NSWorkspace.OpenConfiguration())
                    }
                    sub.addItem(action)
                }
                openWith.submenu=sub;menu.addItem(openWith)
            }
            item(L("Quick Look","快速查看"),"eye"){[weak self] in self?.preview()}
        }
        item(L("Reveal in Finder","在访达中显示"),"folder"){[weak self] in self?.reveal()}
        menu.addItem(.separator())
        item(L("Copy","复制"),"doc.on.doc"){[weak self] in self?.copyPaths(true)}
        item(L("Copy Path","复制路径"),"link"){[weak self] in self?.copyPaths()}
        item(L("Get Info","显示简介"),"info.circle"){[weak self] in self?.inspector=true}
        menu.addItem(.separator())
        item(L("Explain This File","解释此文件"),"text.magnifyingglass"){[weak self] in self?.explain()}
        item(L("Analyze Dependencies","分析依赖关系"),"point.3.connected.trianglepath.dotted"){[weak self] in self?.openDependencies()}
        item(L("Find Duplicates","查找重复文件"),"plus.square.on.square"){[weak self] in self?.findDuplicates()}
        menu.addItem(.separator())
        item(L("Rescan","重新扫描"),"arrow.clockwise"){[weak self] in self?.rescan(true)}
        if canTrash {item(L("Move to Trash…","移至废纸篓…"),"trash"){[weak self] in self?.trash()}}
        return menu
    }
}
@MainActor final class ActionItem:NSMenuItem {
    let performBlock:@MainActor ()->Void
    init(_ name:String,_ symbol:String,_ block:@escaping @MainActor ()->Void){
        performBlock=block
        super.init(title:name,action:#selector(invoke),keyEquivalent:"")
        image=NSImage(systemSymbolName:symbol,accessibilityDescription:nil)
        target=self
    }
    @objc func invoke(){performBlock()}
    required init(coder:NSCoder){performBlock={};super.init(coder:coder)}
}
struct TrashSheet:View {
    let plan:TrashPlan
    @Bindable var model:Workspace
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Label(L("Review before moving to Trash","移至废纸篓前请核对"),systemImage:"trash").font(.title3.bold())
            Text(L("This action moves the listed items to the system Trash. Space generally stays allocated until the Trash is emptied. Other apps may still rely on these files.","确认后将下列项目移入系统废纸篓。通常需清空废纸篓才释放空间。其他应用仍可能依赖这些文件。"))
            List(plan.targets){ target in
                VStack(alignment:.leading,spacing:5){
                    Text(target.path.debugDescription).font(.system(.body,design:.monospaced)).textSelection(.enabled)
                    ForEach(target.risks,id:\.self){risk in Label(risk,systemImage:"exclamationmark.triangle").foregroundStyle(.orange).font(.callout)}
                }.padding(.vertical,5)
            }.frame(minHeight:135,maxHeight:350)
            HStack{
                Text("\(plan.targets.count) · "+L("Estimated","估算")+" "+model.units.interval(plan.totals.upper,missing:plan.totals.missing))
                Spacer()
                Button(L("Cancel","取消")){model.trashPlan=nil}.keyboardShortcut(.cancelAction)
                Button(L("Move to Trash","移至废纸篓"),role:.destructive){model.confirmTrash()}
            }
        }.padding(20).frame(width:570)
    }
}
