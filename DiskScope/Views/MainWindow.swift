import SwiftUI
import QuickLook
struct MainWindow:View {
    @Bindable var model:Workspace
    var body:some View{
        NavigationSplitView(columnVisibility:$model.sideVisibility) {
            Sidebar(model:model).navigationSplitViewColumnWidth(min:164,ideal:198,max:250)
        }detail:{
            VStack(spacing:0){
                if model.verification == .denied{
                    DeniedView(model:model)
                }else if model.loaded{
                    PathBar(model:model)
                    Divider()
                    if model.cachedOnly{CacheBar(model:model);Divider()}
                    PanelContent(model:model)
                }else{
                    StartView(model:model)
                }
                Divider()
                StatusBar(model:model)
            }
            // The pane is hidden while there is nothing to inspect. Only closing it during normal use changes the preference.
            .inspector(isPresented:Binding(get:{model.inspector && model.inspectable},set:{if model.inspectable{model.inspector=$0}})){
                Group{if model.loaded{Inspector(model:model)}else{Color.clear}}.inspectorColumnWidth(min:266,ideal:306,max:430)
            }
            .toolbar{tools}
            .navigationTitle("DiskScope")
            .navigationSubtitle((model.scanRoot as NSString).lastPathComponent)
        }
        .quickLookPreview($model.previewURL)
        .dropDestination(for:URL.self){urls,_ in
            guard let url=urls.first,url.isFileURL,ds_info(url.path).folder else{return false}
            model.scan(url.path);return true
        }
        .sheet(isPresented:Binding(get:{model.trashPlan != nil},set:{if !$0{model.trashPlan=nil}})){
            if let plan=model.trashPlan{TrashSheet(plan:plan,model:model)}
        }
        .alert(item:$model.notice){n in Alert(title:Text(n.title),message:Text(n.message),dismissButton:.default(Text(L("OK","好"))))}
        .onChange(of:model.query){model.filter()}
        .onChange(of:model.listing){UserDefaults.standard.set(model.listing.hidden,forKey:"hidden");model.filter()}
        .onChange(of:model.units){UserDefaults.standard.set(model.units.binary,forKey:"binary")}
        .onChange(of:model.inspector){UserDefaults.standard.set(model.inspector,forKey:"inspector")}
        .onChange(of:model.sideVisibility){UserDefaults.standard.set(model.sideVisibility == .detailOnly,forKey:"sidebarHidden")}
        .onChange(of:model.language){UserDefaults.standard.set(model.language.rawValue,forKey:"interfaceLanguage");model.revision+=1}
        .onExitCommand{model.escape()}
    }
    @ToolbarContentBuilder var tools:some ToolbarContent{
        ToolbarItemGroup {
            Button(L("Back","后退"),systemImage:"chevron.left"){model.go(-1)}.disabled(model.back.isEmpty).help(L("Back","后退"))
            Button(L("Forward","前进"),systemImage:"chevron.right"){model.go(1)}.disabled(model.forward.isEmpty).help(L("Forward","前进"))
        }
        ToolbarItemGroup{
            Button(L("Scan Folder…","扫描文件夹…"),systemImage:"folder.badge.plus"){model.choose()}.help(L("Scan Folder…","扫描文件夹…")).accessibilityIdentifier("choose")
            Button(L("Rescan","重新扫描"),systemImage:"arrow.clockwise"){model.rescan()}.disabled(model.scanRoot.isEmpty || model.busy != nil).help(L("Rescan","重新扫描")).accessibilityIdentifier("rescan")
            Button(model.paused ? L("Resume","继续"):L("Pause","暂停"),systemImage:model.paused ? "play":"pause"){model.pause()}.disabled(!model.canPause).help(model.paused ? L("Resume","继续"):L("Pause","暂停"))
            Button(L("Stop","停止"),systemImage:"stop"){model.stop()}.disabled(model.busy==nil || model.busy == .check).help(L("Stop","停止"))
        }
        ToolbarItem{
            Menu {
                ForEach(Panel.views){p in
                    Button{model.switchPanel(p)}label:{Label(p.title,systemImage:model.panel==p ? "checkmark":p.symbol)}
                }
                Divider()
                ForEach(Panel.analyses.filter{$0 != .applications}){p in
                    Button{model.switchPanel(p)}label:{Label(p.title,systemImage:model.panel==p ? "checkmark":p.symbol)}
                }
            }label:{Label(model.panel.title,systemImage:model.panel.symbol)}
            .disabled(!model.loaded).help(L("View","视图")).accessibilityIdentifier("viewPicker")
        }
        ToolbarItem{
            Menu{
                Picker(L("Size","容量"),selection:$model.listing.metric){ForEach(Metric.allCases){Text($0.title).tag($0)}}
                Picker(L("Order","排序"),selection:$model.listing.order){ForEach(Order.allCases){Text($0.title).tag($0)}}
                Divider()
                Toggle(L("Show Hidden Files","显示隐藏文件"),isOn:$model.listing.hidden)
                Toggle(L("Binary units","二进制容量单位"),isOn:$model.units.binary)
            }label:{Label(L("Sort and display","排序和显示"),systemImage:"arrow.up.arrow.down")}
            .help(L("Sort and display","排序和显示"))
        }
        ToolbarItem{
            SearchBox(model:model,focus:model.searchFocus,text:model.query)
                .frame(minWidth:115,idealWidth:180,maxWidth:240)
        }
        ToolbarItem{
            Button(L("Toggle Inspector","切换检查器"),systemImage:"sidebar.right"){model.inspector.toggle()}.disabled(!model.loaded).help(L("Toggle Inspector","切换检查器")).accessibilityIdentifier("inspector")
        }
    }
}
/// Startup shows the last scan. Checking it against the disk is the user's choice.
struct CacheBar:View{
    @Bindable var model:Workspace
    var body:some View{
        HStack(spacing:9){
            Image(systemName:"clock.arrow.circlepath").foregroundStyle(.secondary)
            Text(L("Showing the last scan. The disk has not been read since.","当前显示上次扫描结果，尚未重新读取磁盘。")).lineLimit(1).foregroundStyle(.secondary)
            Spacer()
            Button(L("Verify and scan","验证并扫描")){model.rescan()}.accessibilityIdentifier("verifyCache")
        }.font(.callout).controlSize(.small).padding(.horizontal,12).frame(height:31)
    }
}
struct PanelContent:View{
    @Bindable var model:Workspace
    var body:some View{
        switch model.panel{
        case .applications:ApplicationsView(model:model)
        case .duplicates:DuplicatesView(model:model)
        case .leftovers:LeftoversView(model:model)
        case .dependencies:DependenciesView(model:model)
        case .treemap where model.query.isEmpty:MapPanel(model:model,style:.treemap)
        case .sunburst where model.query.isEmpty:MapPanel(model:model,style:.sunburst)
        default:
            if model.resultsMode {ResultsBar(model:model)}
            Browser(model:model,flat:model.resultsMode)
        }
    }
}
struct Sidebar:View{
    @Bindable var model:Workspace
    var body:some View{
        let locations=DiskLocation.primary+model.extraLocations,place=model.panel == .columns ? model.place(in:locations):nil
        List{
            Section(L("Locations","位置")){
                ForEach(locations){loc in
                    row(loc.title,loc.symbol,active:loc.path==place){model.visit(loc.path)}
                }
                row(L("External Volumes…","外接卷…"),"externaldrive"){model.refreshVolumes()}.disabled(model.listingVolumes)
                row(L("Custom Folder…","自选文件夹…"),"folder.badge.plus"){model.choose(fresh:false)}
            }
            // Always listed, so that the sidebar does not change its length with every scan.
            Section(L("Analysis","分析")){
                ForEach(Panel.analyses){p in
                    row(p.title,p.symbol,active:model.loaded && model.panel==p){model.switchPanel(p)}
                        .accessibilityIdentifier(p.rawValue)
                }
            }.disabled(!model.loaded)
        }.listStyle(.sidebar)
        .safeAreaInset(edge:.bottom){
            HStack{
                SettingsLink{Image(systemName:"gearshape")}.accessibilityLabel(L("Settings","设置")).help(L("Settings","设置"))
                Spacer()
                Menu{
                    ForEach(Language.allCases){lang in Button(lang.title){model.language=lang}}
                }label:{Label(L("Language","界面语言"),systemImage:"globe")}.menuStyle(.borderlessButton).fixedSize()
            }.padding(13).buttonStyle(.plain).foregroundStyle(.secondary)
        }
    }
    func row(_ title:String,_ symbol:String,active:Bool=false,_ action:@escaping ()->Void)->some View{
        Button(action:action){
            Label(title,systemImage:symbol).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,3).contentShape(Rectangle())
        }.buttonStyle(.plain).listRowBackground(active ? Color.accentColor.opacity(0.16):Color.clear)
    }
}
struct PathBar:View {
    @Bindable var model:Workspace
    var body:some View{
        HStack(spacing:9){
            Button{model.up()}label:{Image(systemName:"arrow.up")}.disabled(model.focus==0).help(L("Go up","返回上一级"))
            ScrollViewReader{proxy in
                ScrollView(.horizontal,showsIndicators:false){
                    HStack(spacing:6){
                        ForEach(model.tree.trail(model.focus),id:\.self){i in
                            if i != 0{Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.tertiary)}
                            Button{model.select([i])}label:{
                                Label(i==0 && model.tree.root=="/" ? "Macintosh HD":model.tree.item(i)?.name ?? "",systemImage:model.tree.item(i)?.info.folder==false ? "doc":"folder")
                                    .lineLimit(1).truncationMode(.middle).frame(maxWidth:240)
                            }.id(i)
                        }
                    }
                }.onChange(of:model.focus){proxy.scrollTo(model.focus,anchor:.trailing)}
            }
            Spacer(minLength:2)
            Text(model.listing.metric.title).foregroundStyle(.secondary)
        }.font(.callout).buttonStyle(.plain).padding(.horizontal,12).frame(height:34)
    }
}
struct ResultsBar:View{
    @Bindable var model:Workspace
    var body:some View{
        HStack{
            if model.query.isEmpty && model.panel == .large{
                Picker(L("Minimum","最小值"),selection:$model.minimumMB){ForEach([0,1,10,100,500,1000,5000],id:\.self){Text("\($0) MB").tag($0)}}.fixedSize().onChange(of:model.minimumMB){model.filter()}
            }
            TextField(L("Extension","扩展名"),text:$model.typeFilter).frame(width:110).onChange(of:model.typeFilter){model.filter()}
            Spacer()
            if model.filtering{ProgressView().controlSize(.small)}
            Button(L("Done","完成")){model.query="";model.typeFilter="";model.switchPanel(.columns)}
        }.controlSize(.small).padding(7)
    }
}
