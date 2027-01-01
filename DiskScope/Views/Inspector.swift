import SwiftUI
import UniformTypeIdentifiers
struct FileDetails:Sendable {
    var entries:[(String,String)]=[]
    static func read(_ p:String,_ a:Item,top:Bool=false)->FileDetails{
        var d=FileDetails()
        guard a.info.error==0,!a.placeholder,!a.excluded else{return d}
        let unknown=L("Unknown","未知")
        if let attr=try? FileManager.default.attributesOfItem(atPath:p){
            if let date=attr[.creationDate] as? Date{d.entries.append((L("Created","创建时间"),date.formatted()))}
            if let owner=attr[.ownerAccountName] as? String{d.entries.append((L("Owner","所有者"),owner))}
            if let mode=attr[.posixPermissions] as? NSNumber{d.entries.append((L("Permissions","权限"),String(format:"%04o",mode.intValue)))}
        }
        if !a.placeholder && !a.info.link{
            let attrs=try? URL(fileURLWithPath:p).resourceValues(forKeys:[.volumeUUIDStringKey,.volumeLocalizedFormatDescriptionKey,.contentAccessDateKey,.totalFileAllocatedSizeKey])
            d.entries.append((L("File system","文件系统"),attrs?.volumeLocalizedFormatDescription ?? unknown))
            d.entries.append((L("Volume ID","卷标识"),attrs?.volumeUUIDString ?? String(a.info.dev)))
            if let access=attrs?.contentAccessDate{d.entries.append((L("Last access · reported","最近访问 · 系统报告"),access.formatted()))}
            if top,let space=try? URL(fileURLWithPath:p).resourceValues(forKeys:[.volumeAvailableCapacityKey,.volumeAvailableCapacityForImportantUsageKey]),let free=space.volumeAvailableCapacity,let more=space.volumeAvailableCapacityForImportantUsage{
                let size=ByteUnits(binary:UserDefaults.standard.bool(forKey:"binary")).string(max(0,more-Int64(free)))
                d.entries.append((L("Purgeable · estimated","可清除空间 · 估算"),more>0 ? size:unknown))
                // Listing snapshots needs an entitlement that only Apple grants.
                d.entries.append((L("Local snapshots","本地快照"),unknown))
            }
            if a.info.regular {
                let clone=ds_clone(p)
                if clone != 0 {d.entries.append((L("APFS clone ID","APFS 克隆标识"),String(clone)))}
            }
        }
        return d
    }
}
struct Inspector:View {
    @Bindable var model:Workspace
    @State private var details=FileDetails()
    @State private var insight:Insight?
    /// The item that details and insight describe.
    @State private var shown=""
    /// Starting another scan empties the result while this view is still on screen.
    var entry:Item{model.tree.item(model.focus) ?? Item(name:"",info:DSInfo(),parent:-1)}
    var path:String{model.selectionPath}
    var body:some View{
        VStack(spacing:0){
            ScrollViewReader{proxy in ScrollView{
                VStack(alignment:.leading,spacing:11){
                    HStack(spacing:10){
                        Image(nsImage:FileCell.fileIcon(entry,path)).resizable().frame(width:34,height:34)
                        VStack(alignment:.leading,spacing:2){
                            Text(model.selected.count>1 ? "\(model.selected.count) "+L("selected","项已选"):entry.name).font(.headline).lineLimit(2).truncationMode(.middle)
                            Text(kind).font(.callout).lineLimit(1).foregroundStyle(.secondary)
                        }
                    }
                    if model.selected.count<=1{Text(path).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(5).truncationMode(.middle).help(path).accessibilityIdentifier("inspectorPath")}
                    if let status=entry.status {Label(status,systemImage:entry.partial ? "exclamationmark.triangle":"info.circle").font(.callout).foregroundStyle(entry.partial ? Color.orange:Color.secondary)}
                    if model.selected.count<=1,case let n=model.tree.deniedCount(in:model.focus),n>0{
                        Text(Tree.withoutPermission(n)+" · "+L("not included in the sizes below","未计入下列容量")).font(.callout).foregroundStyle(.secondary)
                    }
                    Divider()
                    group(L("Storage","储存空间"))
                    pair(L("Logical","逻辑容量"),model.units.string(model.totals.logical,precise:true))
                    pair(L("Allocated","分配容量"),model.units.string(model.totals.disk,precise:true))
                    pair(L("Reclaimable","可释放容量"),model.units.interval(model.totals.upper,missing:model.totals.missing))
                    Text(L("Estimate after emptying the Trash. Other hard links, APFS clones and snapshots can retain blocks. Purgeable space is managed by macOS.","估算以清空废纸篓后为准。硬链接、APFS 克隆与快照可能保留数据块。可清除空间由系统管理。")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    if model.selected.count<=1{
                        metadata
                        InsightSections(model:model,insight:insight)
                    }
                    if model.tree.denied>0{
                        Divider()
                        Button(L("Show access issues","查看访问问题")){model.switchPanel(.issues)}
                        Text(L("Restricted folders are excluded. Grant access manually only if needed.","未计入受限目录。如有需要，可自行在系统设置中授权。")).font(.caption).foregroundStyle(.secondary)
                        Button(L("Full Disk Access settings…","完全磁盘访问权限设置…")){model.permissionSettings()}
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(15)
            }.onChange(of:model.inspectorRequest){withAnimation(nil){proxy.scrollTo(model.inspectorSection,anchor:.top)}}
            .onAppear{if model.inspectorSection != .storage{DispatchQueue.main.async{proxy.scrollTo(model.inspectorSection,anchor:.top)}}}}
            Divider()
            HStack(spacing:12){
                action("arrow.up.forward.app",L("Open","打开")){model.open(model.focus)}
                action("eye",L("Quick Look","快速查看")){model.preview()}
                action("folder",L("Reveal in Finder","在访达中显示")){model.reveal()}
                action("doc.on.doc",L("Copy Path","复制路径")){model.copyPaths()}
                action("arrow.clockwise",L("Rescan","重新扫描")){model.rescan(true)}
                Spacer()
                action("trash",L("Move to Trash…","移至废纸篓…")){model.trash()}.disabled(!model.canTrash)
            }.disabled(!model.selectionAllowed).padding(12)
        }
        .accessibilityElement(children:.contain).accessibilityIdentifier("detailsPane")
        .task(id:"\(model.revision):\(model.focus):\(model.analysis.versions.count):\(model.analysis.versions.values.map(\.uuidString).sorted().joined())"){
            // A new scan of the same item replaces the rows at once. Clearing them first would move everything below.
            if shown != path || !model.loaded || model.cachedOnly{details=FileDetails();insight=nil;shown=path}
            // A cached result is shown without touching the scanned folder.
            guard model.loaded,!model.cachedOnly else{return}
            let p=path,a=entry,top=model.focus==0
            let value=await Task.detached(priority:.utility){FileDetails.read(p,a,top:top)}.value
            if Task.isCancelled{return}
            details=value
            let t=model.tree,id=model.focus,apps=model.analysis.applications,graph=model.analysis.graph,units=model.units
            let found=await Task.detached(priority:.utility){Insight.read(t,id,apps:apps,graph:graph,units:units)}.value
            if !Task.isCancelled{insight=found}
        }
    }
    var kind:String{
        if model.selected.count>1{return L("Combined selection","合并选区")}
        if entry.info.folder{return L("Folder","文件夹")}
        if entry.info.link{return L("Symbolic link","符号链接")}
        return UTType(filenameExtension:entry.ext)?.localizedDescription ?? L("File","文件")
    }
    @ViewBuilder var metadata:some View{
        Divider()
        group(L("General","通用"))
        pair(L("Modified","修改时间"),entry.modifiedDate.formatted())
        pair("inode",String(entry.info.ino))
        if !entry.info.folder {
            pair(L("Hard links","硬链接"),String(entry.info.links))
            let compressed=entry.info.flags & 0x20 != 0
            pair(L("Compressed","已压缩"),compressed ? L("Yes","是"):L("No","否"))
            pair(L("Sparse","稀疏文件"),entry.allocated<entry.logical && !compressed && !entry.placeholder ? L("Possible","可能"):L("Unknown","未知"))
            pair(L("Cloud placeholder","云端占位文件"),entry.placeholder ? L("Yes","是"):L("Not flagged","未标记"))
        }
        ForEach(Array(details.entries.enumerated()),id:\.offset){_,pairing in pair(pairing.0,pairing.1)}
    }
    func group(_ name:String)->some View{Text(name).font(.system(.subheadline,weight:.semibold))}
    func pair(_ title:String,_ value:String)->some View{
        HStack(alignment:.firstTextBaseline,spacing:8){
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength:0)
            Text(value).monospacedDigit().multilineTextAlignment(.trailing).textSelection(.enabled)
        }.font(.callout)
    }
    func action(_ symbol:String,_ title:String,_ action:@escaping ()->Void)->some View{
        Button(action:action){Image(systemName:symbol).frame(width:18,height:17)}.buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
}
