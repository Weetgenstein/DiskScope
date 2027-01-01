import SwiftUI
import QuickLook
@main struct DiskScopeApp:App {
    @State private var model=Workspace()
    var body:some Scene {
        Window("DiskScope",id:"main"){
            MainWindow(model:model)
                .environment(\.locale,model.language == .system ? .autoupdatingCurrent:Locale(identifier:model.language.rawValue))
                .task{model.launch()}
                .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)){_ in model.shutdown()}
                .frame(minWidth:760,minHeight:460)
        }.defaultSize(width:1320,height:810)
        .commands{
            CommandGroup(replacing:.newItem) {
                Button(L("Scan Folder…","扫描文件夹…")){model.choose()}.keyboardShortcut("o")
                Button(L("Rescan","重新扫描")){model.rescan()}.keyboardShortcut("r").disabled(model.scanRoot.isEmpty)
                Divider()
                Button(L("Reveal in Finder","在访达中显示")){model.reveal()}.disabled(!model.selectionAllowed)
                Button(L("Quick Look","快速查看")){model.preview()}.disabled(!model.selectionAllowed)
                Button(L("Copy Path","复制路径")){model.copyPaths()}.keyboardShortcut("c",modifiers:[.command,.option]).disabled(!model.selectionAllowed)
                Button(L("Move to Trash…","移至废纸篓…")){model.trash()}.keyboardShortcut(.delete,modifiers:.command).disabled(!model.canTrash)
            }
            CommandMenu(L("Analysis","分析")){
                Button(L("Explain This File","解释此文件")){model.explain()}.keyboardShortcut("e").disabled(!model.loaded)
                Button(L("Analyze Dependencies","分析依赖关系")){model.openDependencies()}.disabled(!model.canAnalyze)
                Button(L("Find Duplicates","查找重复文件")){model.findDuplicates()}.disabled(!model.canAnalyze || !model.selectionAllowed)
                Divider()
                ForEach(Panel.analyses){p in Button(p.title){model.switchPanel(p)}.disabled(!model.loaded)}
            }
            CommandGroup(after:.toolbar){
                ForEach(Array(Panel.views.enumerated()),id:\.element){i,p in Button(p.title){model.switchPanel(p)}.keyboardShortcut(KeyEquivalent(Character(String(i+1)))).disabled(!model.loaded)}
                Divider()
                Button(L("Toggle Inspector","切换检查器")){model.inspector.toggle()}.keyboardShortcut("i")
                Button(L("Show Hidden Files","显示隐藏文件")){model.listing.hidden.toggle()}.keyboardShortcut(".",modifiers:[.command,.shift])
                Button(L("Search","搜索")){model.searchFocus+=1}.keyboardShortcut("f")
                Button(L("Back","后退")){model.go(-1)}.keyboardShortcut("[").disabled(model.back.isEmpty)
                Button(L("Forward","前进")){model.go(1)}.keyboardShortcut("]").disabled(model.forward.isEmpty)
            }
        }
        Settings{Preferences(model:model)}
    }
}
struct Preferences:View{
    @Bindable var model:Workspace
    var body:some View{
        TabView{
            GeneralPreferences(model:model).tabItem{Label(L("General","通用"),systemImage:"gearshape")}
            AIPreferences(model:model).tabItem{Label(L("AI","AI"),systemImage:"text.bubble")}
        }.frame(width:490,height:380)
    }
}
struct GeneralPreferences:View {
    @Bindable var model:Workspace
    var body:some View{
        Form{
            Picker(L("Language","界面语言"),selection:$model.language){ForEach(Language.allCases){Text($0.title).tag($0)}}
            Picker(L("Units","容量单位"),selection:$model.units.binary){
                Text("KB · MB · GB · TB").tag(false)
                Text("KiB · MiB · GiB · TiB").tag(true)
            }
            Toggle(L("Show Hidden Files","显示隐藏文件"),isOn:$model.listing.hidden)
            Text(L("The local index contains metadata for the current scan only. Analysis runs offline by default.","本地索引只保存当前扫描的元数据。分析默认离线运行。")).font(.callout).foregroundStyle(.secondary)
            Button(L("Full Disk Access settings…","完全磁盘访问权限设置…")){model.permissionSettings()}
            Text(L("Only grant access if you need to inspect restricted folders.","仅在需要检查受限目录时由你自行授权。")).font(.caption).foregroundStyle(.secondary)
        }.formStyle(.grouped)
    }
}
