import SwiftUI
struct StartView:View {
    @Bindable var model:Workspace
    var body:some View{
        VStack(spacing:16){
            if model.busy != nil {
                ProgressView()
                Text(model.paused ? L("Paused","已暂停"):model.busy?.title ?? "").font(.headline)
                Text(model.scanRoot).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                // Fixed widths: only the digits change while the scan runs.
                let done=model.progress ?? ScanProgress()
                HStack(spacing:14){
                    Label(done.files.formatted(),systemImage:"doc").frame(width:120,alignment:.trailing).accessibilityLabel(L("Files","文件")+" "+done.files.formatted())
                    Label(String(format:"%.0f s",done.seconds),systemImage:"clock").frame(width:120,alignment:.leading)
                }.monospacedDigit().foregroundStyle(.secondary).lineLimit(1).accessibilityIdentifier("scanProgress")
                Button(L("Stop","停止")){model.stop()}
            } else {
                VStack(alignment:.leading,spacing:12){
                    Text(L("Choose a location to scan","选择扫描位置")).font(.title2.weight(.semibold))
                    Text(L("Inspect storage without changing files. Drop a folder here or choose a volume.","扫描只读取文件元数据。将文件夹拖到这里，或选择一个磁盘。")).foregroundStyle(.secondary)
                    Divider()
                    ForEach([DiskLocation.primary[0]]+model.extraLocations){loc in
                        HStack(spacing:15){
                            Image(systemName:loc.symbol).resizable().scaledToFit().foregroundStyle(.secondary).frame(width:40,height:40)
                            VStack(alignment:.leading,spacing:6){
                                Text(loc.title).font(.headline)
                                if loc.path=="/",let size=model.diskSize,size>0,let available=model.free{
                                    ProgressView(value:Double(max(0,size-available)),total:Double(size)).progressViewStyle(.linear)
                                    Text(model.units.string(available)+" "+L("available","可用")+" · "+model.units.string(size)+" "+L("total","总计")).foregroundStyle(.secondary).font(.callout)
                                }else{Text(loc.path).foregroundStyle(.secondary)}
                            }
                            Spacer()
                            Button(L("Scan","扫描")){model.visit(loc.path)}.accessibilityIdentifier("startScan")
                        }.padding(.vertical,8)
                        Divider()
                    }
                    if let cached=model.saved {
                        HStack{
                            Label(cached.name,systemImage:"externaldrive.badge.clock").lineLimit(1)
                            Text(L("Cached","缓存结果")+" · "+cached.count.formatted()).foregroundStyle(.secondary)
                            Spacer()
                            Button(L("Verify and scan","验证并扫描")){model.resumeSaved()}.help(cached.path).accessibilityIdentifier("verifyCache")
                        }
                        Divider()
                    }
                    HStack{
                        Button(L("Scan Folder…","扫描文件夹…"),systemImage:"folder.badge.plus"){model.choose()}.buttonStyle(.borderedProminent)
                        Spacer()
                        Button(L("Home","个人文件夹")){model.visit(FileManager.default.homeDirectoryForCurrentUser.path)}
                        Button(L("Applications","应用程序")){model.visit("/Applications")}
                    }
                }.frame(maxWidth:525)
            }
        }.padding(30).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(nsColor:.textBackgroundColor))
    }
}
/// Shown when macOS refuses the chosen folder. Nothing retries until the user asks.
struct DeniedView:View{
    @Bindable var model:Workspace
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Label(L("Permission Denied","权限不足"),systemImage:"lock").font(.title2.weight(.semibold)).accessibilityIdentifier("deniedTitle")
            Text(model.scanRoot).foregroundStyle(.secondary).lineLimit(3).truncationMode(.middle).textSelection(.enabled)
            Text(L("macOS did not allow DiskScope to read this folder. DiskScope will not ask again by itself. Allow access in System Settings if you want to scan it, then try again.","macOS 未允许 DiskScope 读取此文件夹，DiskScope 不会自行反复请求。如需扫描，请在系统设置中允许访问，然后重试。")).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack{
                Button(L("Full Disk Access settings…","完全磁盘访问权限设置…")){model.permissionSettings()}.buttonStyle(.borderedProminent)
                Button(L("Try Again","重试")){model.rescan()}
                Spacer()
                Button(L("Scan Folder…","扫描文件夹…")){model.choose()}
            }
        }.frame(maxWidth:525).padding(30).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(nsColor:.textBackgroundColor))
    }
}
struct StatusBar:View{
    @Bindable var model:Workspace
    private var busyTitle:String?{model.paused ? L("Paused","已暂停"):model.busy?.title}
    var body:some View{
        HStack(spacing:9){
            if let warning=model.warning {
                Button{model.revealError(warning)}label:{Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange)}.help(warning)
            }
            // What the app is doing takes the place of the state, so that nothing beside it moves when work starts or ends.
            state.frame(minWidth:118,alignment:.leading).opacity(busyTitle==nil ? 1:0).accessibilityHidden(busyTitle != nil)
                .overlay(alignment:.leading){
                    if let busyTitle{
                        HStack(spacing:6){
                            Text(busyTitle).fontWeight(.medium).accessibilityIdentifier("state")
                            if !model.paused{ProgressView().controlSize(.small).scaleEffect(0.85).frame(width:16,height:16)}
                        }.fixedSize()
                    }
                }
                .layoutPriority(1)
            if model.loaded {
                Text(model.selectionPath).lineLimit(1).truncationMode(.middle).frame(minWidth:38,maxWidth:.infinity,alignment:.leading).help(model.selectionPath)
                if model.changed && model.busy==nil{
                    Text(L("Disk changed","磁盘有变化")).fixedSize()
                    Button(L("Update","更新")){model.update()}.foregroundStyle(Color.accentColor).fixedSize().accessibilityIdentifier("update")
                        .help(L("Files changed since this scan. Only the changed folders are read again, or everything if there are too many.","扫描后文件有变化。点击只重新读取有变化的文件夹，变化过多时会完整扫描。"))
                }
                if !model.selected.isEmpty {
                    Text("\(model.selected.count) · "+model.units.string(model.totals.disk)).accessibilityIdentifier("selectionSize")
                }
                if let gaps=model.tree.errorSummary,model.incompleteReason==nil{
                    Button{model.switchPanel(.issues)}label:{Label(gaps,systemImage:"exclamationmark.triangle").foregroundStyle(.orange)}.help(L("Click to see these locations.","点击查看这些位置。"))
                }
                Label(model.tree.files.formatted(),systemImage:"doc")
                Label(model.tree.folders.formatted(),systemImage:"folder")
                Text(String(format:"%.2f s",model.tree.elapsed))
            }else{Spacer()}
            if let free=model.free{Text(model.units.string(free)+" "+L("available","可用"))}
        }.font(.system(size:11)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).buttonStyle(.plain)
        .padding(.horizontal,12).frame(height:27)
    }
    @ViewBuilder private var state:some View{
        if let reason=model.incompleteReason{
            Button{if model.failed,let warning=model.warning{model.revealError(warning)}else{model.switchPanel(model.tree.errors>0 ? .issues:model.panel)}}label:{
                Text(model.verification.title).fontWeight(.medium)+Text(" · "+reason).foregroundStyle(.orange)
            }.accessibilityIdentifier("state").help(L("Sizes marked ≥ leave out what could not be read.","带 ≥ 的容量不含未能读取的内容。")+(model.tree.errors>0 ? " "+L("Click to see these locations.","点击查看这些位置。"):""))
        }else{
            Text(model.verification.title).fontWeight(.medium).accessibilityIdentifier("state")
        }
    }
}
