import AppKit
import Observation
import SwiftUI

enum Panel: String, CaseIterable,Identifiable,Sendable {
    case columns,treemap,sunburst,applications,large,duplicates,leftovers,caches,dependencies,issues
    static let views:[Panel]=[.columns,.treemap,.sunburst]
    static let drawn:Set<Panel>=[.treemap,.sunburst]
    static let analyses:[Panel]=[.applications,.large,.duplicates,.leftovers,.caches,.dependencies,.issues]
    var id:String{rawValue}
    var title:String{
        switch self{
        case .columns: L("Columns","多栏")
        case .treemap:L("Treemap","矩形树图")
        case .sunburst:L("Sunburst","旭日图")
        case .applications:L("Applications","应用程序")
        case .large:L("Large Files","大文件")
        case .duplicates:L("Duplicate Files","重复文件")
        case .leftovers:L("Leftovers","卸载残留")
        case .dependencies:L("Dependencies","依赖关系")
        case .caches:L("Caches","缓存")
        case .issues:L("Access issues","访问问题")
        }
    }
    var symbol:String{
        switch self{
        case .columns:"rectangle.split.3x1"
        case .treemap:"square.grid.3x1.below.line.grid.1x2"
        case .sunburst:"chart.pie"
        case .applications:"square.grid.2x2"
        case .large:"doc.text.magnifyingglass"
        case .duplicates:"plus.square.on.square"
        case .leftovers:"shippingbox"
        case .dependencies:"point.3.connected.trianglepath.dotted"
        case .caches:"archivebox"
        case .issues:"exclamationmark.triangle"
        }
    }
}
enum Operation:Equatable { case scan,indexing,check
    var title:String{
        switch self {
        case .scan:L("Scanning","正在扫描")
        case .indexing:L("Saving index","正在写入索引")
        case .check:L("Checking selection","正在核对选区")
        }
    }
}
enum InspectorSection:String,Sendable{case storage,application,dependencies,explanation}
/// The folder the user looks at while a scan runs on another thread.
final class SharedPath:@unchecked Sendable{
    private let lock=NSLock()
    private var value:String?
    var current:String?{get{lock.withLock{value}} set{lock.withLock{value=newValue}}}
}
struct Notice:Identifiable{let id=UUID();let title:String;let message:String}
struct Destination:Equatable {
    var path:String
    var panel:Panel
}
struct DiskLocation:Identifiable,Hashable,Sendable{
    let path:String,title:String,symbol:String
    var id:String{path}
    static var primary:[DiskLocation] {
        let h=FileManager.default.homeDirectoryForCurrentUser.path
        return [
            .init(path:"/",title:"Macintosh HD",symbol:"internaldrive"),
            .init(path:h,title:L("Home","个人文件夹"),symbol:"house"),
            .init(path:"/Applications",title:L("Applications","应用程序"),symbol:"square.grid.2x2"),
            .init(path:h+"/Documents",title:L("Documents","文稿"),symbol:"doc"),
            .init(path:h+"/Downloads",title:L("Downloads","下载"),symbol:"arrow.down.circle")]
    }
}
@MainActor @Observable final class Workspace {
    var tree=Tree(root:"")
    var revision=0
    var scanRoot=""
    var saved:IndexSummary?
    @ObservationIgnored var access=ScanAccess()
    var listingVolumes=false
    var panel=Panel.columns
    var selected=[Int]()
    var totals=Totals()
    var listing=Listing(hidden:UserDefaults.standard.bool(forKey:"hidden"))
    var units=ByteUnits(binary:UserDefaults.standard.bool(forKey:"binary"))
    var language=Language.current
    var inspector=UserDefaults.standard.object(forKey:"inspector") as? Bool ?? true
    var sideVisibility:NavigationSplitViewVisibility=UserDefaults.standard.bool(forKey:"sidebarHidden") ? .detailOnly:.all
    var verification=Verification.none
    var busy:Operation?
    var paused=false
    var query=""
    var searchFocus=0
    var notice:Notice?
    var trashPlan:TrashPlan?
    var previewURL:URL?
    var free:Int64?
    var diskSize:Int64?
    var warning:String?
    var stopped=false
    var failed=false
    var extraLocations=[DiskLocation]()
    var back=[Destination]()
    var forward=[Destination]()
    var resultIDs=[Int]()
    var filtering=false
    var minimumMB=100
    var typeFilter=""
    var live=true
    /// The scanned folder changed since it was read.
    var changed=false
    /// Shown instead of a result while a location is scanned for the first time.
    var progress:ScanProgress?
    var activeColumn=0
    var focusRequest=0
    /// The folder drawn by Treemap and Sunburst. Selecting one of its items keeps the folder on screen.
    var canvas=0
    var inspectorSection=InspectorSection.storage
    var inspectorRequest=0
    let analysis=AnalysisCenter()
    var ai=AISettings.load()
    @ObservationIgnored let visible=SharedPath()
    @ObservationIgnored var token=Control()
    @ObservationIgnored var generation=0
    @ObservationIgnored var filterToken=0
    @ObservationIgnored var selectionToken=0
    @ObservationIgnored var events:Events?
    @ObservationIgnored var pending=Changes()
    @ObservationIgnored var lastRead=LastRead()
    /// The result on screen was completely read in this session, so its location need not be scanned again.
    @ObservationIgnored var scanned=false
    /// What a running scan took over from the result on screen, given back if it is stopped.
    @ObservationIgnored var interrupted:(changes:Changes,access:ScanAccess)?
    @ObservationIgnored var partial:Tree?
    @ObservationIgnored var kept=[KeptScan]()
    /// Chosen paths that lead to another folder through a symbolic link.
    @ObservationIgnored var aliases=[String:String]()
    @ObservationIgnored var searchTask:Task<Void,Never>?
    @ObservationIgnored var started=false
    @ObservationIgnored let cache:Cache
    @ObservationIgnored let hydrationGuard:Bool
    @ObservationIgnored let testing:Bool
    @ObservationIgnored let savesIndex:Bool
    #if DEBUG
    @ObservationIgnored var fixture:UITestFolder?
    #endif
    init(isolated:Bool=ProcessInfo.processInfo.arguments.contains("--isolated")){
        hydrationGuard=ds_no_hydration()==0
        let fm=FileManager.default
        testing=isolated
        var saves = !isolated
        var base=testing ? fm.temporaryDirectory.appendingPathComponent("DiskScope-UI-"+UUID().uuidString) :
            fm.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("DiskScope")
        #if DEBUG
        Measure.mark()
        if testing,let folder=Measure.cacheFolder{base=folder;saves=true}
        #endif
        cache=Cache(folder:base);savesIndex=saves
        #if DEBUG
        if testing && Measure.scans{return}
        #endif
        if saves && hydrationGuard{showLastScan()}
    }
    var loaded:Bool{!tree.nodes.isEmpty}
    var focus:Int{selected.first ?? 0}
    var directory:Int{
        guard loaded,selected.count>0 else{return 0}
        if selected.count==1 && tree.nodes[focus].info.folder{return focus}
        return max(0,tree.nodes[focus].parent)
    }
    /// The last scan shown at startup. Nothing in the scanned folder is read until the user asks.
    var cachedOnly:Bool{loaded && verification == .cached && access.root==nil}
    /// The Inspector stays open while one result replaces another. Hiding it for a moment would be reported as closed by the user.
    var inspectable:Bool{(loaded || busy == .scan) && verification != .denied}
    /// Why a result is incomplete, in a few words for the status bar.
    var incompleteReason:String?{
        guard loaded,verification == .incomplete else{return nil}
        var parts=[String]()
        if stopped{parts.append(L("scan stopped","扫描已停止"))}
        // The warning next to the state has the details.
        if failed{parts.append(L("location unavailable, showing the last scan","位置不可用，显示上次结果"))}
        if let gaps=tree.errorSummary{parts.append(gaps)}
        if parts.isEmpty{parts.append(L("some folders are not downloaded from the cloud","部分云端文件夹未下载"))}
        return parts.isEmpty ? nil:parts.joined(separator:" · ")
    }
    var selectionPath:String{loaded ? tree.path(focus):scanRoot}
    var directions:[Int] {loaded ? tree.trail(directory):[]}
    var current:Destination {Destination(path:selectionPath,panel:panel)}
    var selectionAllowed:Bool{loaded && !selected.isEmpty && selected.allSatisfy{$0>0}}
    var canTrash:Bool{selectionAllowed && busy==nil && (verification == .verified || verification == .incomplete) && selected.allSatisfy{!tree.nodes[$0].partial && !tree.nodes[$0].placeholder}}
    var canPause:Bool{busy == .scan}
    /// Lists made from the whole scan. Analyses filter their own rows instead.
    var resultsMode:Bool{[.large,.caches,.issues].contains(panel) || !query.isEmpty && ![.applications,.duplicates,.leftovers,.dependencies].contains(panel)}
    func launch() {
        guard !started else{return}
        started=true
        guard hydrationGuard else{notice=Notice(title:L("Scan disabled","无法扫描"),message:L("Could not prevent cloud downloads.","无法阻止云端占位文件下载。"));return}
        #if DEBUG
        let args=ProcessInfo.processInfo.arguments
        if testing && args.contains("--ui-fixture"){
            do{
                fixture=try UITestFolder(wide:args.contains("--wide"))
                if let fixture{scan(fixture.url.path)}
            }catch{revealError(error.localizedDescription)}
            return
        }
        let measured=testing && Measure.start(self)
        if measured && Measure.scans{return}
        #endif
        if testing && !savesIndex{return}
        let cache=cache,g=generation
        Task.detached(priority:.userInitiated){[weak self] in
            let summary=cache.summary()
            let info=try? FileManager.default.attributesOfFileSystem(forPath:"/")
            await self?.offer(summary,g,info?[.systemFreeSize] as? Int64,info?[.systemSize] as? Int64)
        }
    }
    /// Some network volumes report no capacity at all, which is not the same as a full disk.
    nonisolated static func reported(_ available:Int64?,_ size:Int64?)->Int64?{(size ?? 0)>0 ? available:nil}
    func offer(_ summary:IndexSummary?,_ g:Int,_ available:Int64?,_ size:Int64?){
        guard generation==g,access.root==nil else{return}
        saved=summary;free=Self.reported(available,size);diskSize=size
    }
    /// Reads only this app's own index, while the window is still being created.
    private func showLastScan(){
        let cache=cache,g=generation
        Task.detached(priority:.userInitiated){[weak self] in
            if let last=cache.restore(){await self?.restore(last,g)}
        }
    }
    private func restore(_ last:Tree,_ g:Int){
        guard generation==g,access.root==nil,!loaded else{return}
        scanRoot=last.root;publish(last,state:.cached)
    }
    func resumeSaved(){
        guard let saved else{return}
        scan(saved.path,loadCache:true)
    }
    func refreshVolumes(){
        guard !testing else{return}
        listingVolumes=true
        Task.detached(priority:.utility){[weak self] in
            let volumes=FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys:nil,options:[.skipHiddenVolumes]) ?? []
            let extra=volumes.filter{$0.path != "/" && $0.path != "/System/Volumes/Data"}.map{DiskLocation(path:$0.path,title:$0.lastPathComponent,symbol:"externaldrive")}
            await self?.setVolumes(extra)
        }
    }
    func setVolumes(_ extra:[DiskLocation]){
        listingVolumes=false;extraLocations=extra
        if extra.isEmpty{revealError(L("No other mounted volumes found.","没有找到其他已挂载的卷。"))}
    }
    func revealError(_ message:String){notice=Notice(title:"DiskScope",message:message)}
    func choose(fresh:Bool=true){
        let panel=NSOpenPanel();panel.canChooseDirectories=true;panel.canChooseFiles=false
        panel.allowsMultipleSelection=false;panel.prompt=L("Scan","扫描")
        panel.treatsFilePackagesAsDirectories=true
        if panel.runModal() == .OK,let path=panel.url?.path {if fresh{scan(path)}else{visit(path)}}
    }
    /// Reads a folder. `keep` leaves the current result on screen until the new one is complete.
    /// `background` marks an update of that result, which never asks again for folders that were refused.
    func scan(_ root:String,keep:Bool=false,changes:Changes?=nil,background:Bool=false,loadCache:Bool=false) {
        guard hydrationGuard,!root.isEmpty else{return}
        if background {
            guard access.accepts(root),live,keep,loaded else{return}
        }
        token.cancel();abandon()
        if !keep{setAside(before:root)}
        let earlier=access
        if !background{access.begin(root)}
        let denied=access.denied
        token=Control();generation+=1
        paused=false;warning=nil;stopped=false;failed=false;busy = .scan
        let previous=keep && loaded && changes?.all==false ? tree:nil
        if !keep {
            events=nil;pending=Changes();live=true;scanned=false
            analysis.clear();clearView();tree=Tree(root:"");revision+=1;scanRoot=root
            verification = .scanning
        }
        if events==nil && live {watch(root)}
        // Whatever happened up to now is part of what this scan reads.
        lastRead=LastRead(id:Events.now,changes:previous==nil ? nil:changes)
        let batch=pending.take(previous==nil ? nil:changes)
        if scanned{interrupted=(batch,earlier)}
        changed = !pending.isEmpty
        let cache=cache,g=generation,token=token,visible=visible
        let expected=background ? tree.nodes.first?.info:nil
        let first = !keep || !loaded,names=keep && loaded && previous==nil ? tree:nil
        progress=first ? ScanProgress():nil
        Task.detached(priority:.userInitiated){[weak self] in
            do {
                if loadCache,let cached=try? cache.connect().load(root){
                    await self?.receive(cached,g,cached:true)
                }
                let scanner=Scanner(control:token,skip:cache.folder.path,denied:denied,expected:expected,names:names,visible:{visible.current},deep:changes?.deep)
                let t=try scanner.scan(root,reuse:previous,dirty:changes?.paths ?? []){[weak self] t in
                    if first {Task { @MainActor in self?.receive(t,g) }}
                }
                guard token.ready() else{return}
                let space=t.nodes[0].info.denied ? nil:try? FileManager.default.attributesOfFileSystem(forPath:t.root)
                await self?.completeScan(t,g,space?[.systemFreeSize] as? Int64,space?[.systemSize] as? Int64)
                guard token.ready() else{return}
                if self?.savesIndex==true && !t.nodes[0].info.denied {
                    try cache.update(t,token)
                }
                await self?.finish(g,nil)
            }catch ScanFailure.cancelled{}catch{
                let refused:Bool
                if case ScanFailure.invalidRoot(let code)=error{refused=code==EACCES || code==EPERM}else{refused=false}
                await self?.finish(g,error.localizedDescription,denied:refused)
            }
        }
    }
    func watch(_ root:String,since:UInt64?=nil) {
        events=Events(root,skip:cache.folder.path,since:since){[weak self] c in
            Task{ @MainActor in self?.changes(c,root) }
        }
        if events==nil {warning=L("Changes on this disk cannot be detected. Rescan to see the current state.","无法检测此磁盘上的变化，请重新扫描以查看最新状态。")}
    }
    /// Only notes what changed. Nothing is read until the user asks for it.
    func changes(_ c:Changes,_ root:String){
        if scanRoot==root{
            guard live,access.accepts(root) else{return}
            pending.merge(lastRead.unread(c,access))
            if !pending.isEmpty && !changed{changed=true}
        }else if let i=kept.firstIndex(where:{$0.tree.root==root}){
            kept[i].pending.merge(kept[i].lastRead.unread(c,kept[i].access))
        }
    }
    /// Reads the changed folders again, or everything if too much changed.
    func update(){
        guard busy==nil,trashPlan==nil,!pending.isEmpty else{return}
        scan(scanRoot,keep:true,changes:pending,background:true)
    }
    /// The first scan of a location only reports its progress. The result appears once, when it is complete.
    func receive(_ t:Tree,_ g:Int,cached:Bool=false){
        guard g==generation,busy == .scan else{return}
        if cached{publish(t,state:.cached);return}
        partial=t;progress=ScanProgress(files:t.files,folders:t.folders,seconds:t.elapsed)
    }
    func completeScan(_ t:Tree,_ g:Int,_ available:Int64?,_ size:Int64?){
        guard g==generation else{return}
        access.record(t.root,t.deniedPaths)
        if t.nodes[0].info.denied {events=nil;live=false;pending=Changes()}
        // The folder was chosen through a symbolic link. Changes since the scan began are still reported.
        if t.root != scanRoot{aliases[scanRoot]=t.root;events=nil;scanRoot=t.root;if live{watch(t.root,since:lastRead.id)}}
        free=Self.reported(available,size);diskSize=size
        progress=nil;partial=nil;interrupted=nil;scanned = !t.nodes[0].info.denied;changed = !pending.isEmpty
        if scanned{kept.removeAll{Self.entry(t,$0.tree.root).map{!t.nodes[$0].info.denied} ?? false}}
        publish(t,state:.outcome(t))
        busy = .indexing
    }
    func publish(_ new:Tree,state:Verification){
        let previous=selected.map{tree.path($0)},drawn=loaded ? tree.path(canvas):new.root
        FileCell.exactIcons=access.root != nil
        tree=new;revision+=1;verification=state
        selected=previous.compactMap{new.lookup($0)}
        canvas=new.lookup(drawn) ?? directory
        activeColumn=min(activeColumn,max(0,directions.count-1))
        updateTotals();filter()
    }
    func finish(_ g:Int,_ error:String?,denied:Bool=false){
        guard g==generation else{return}
        if let error{
            if busy == .scan {
                failed=true;verification=denied ? .denied:.incomplete;events=nil;access.end();pending=Changes()
                scanned=false;changed=false;progress=nil;partial=nil;interrupted=nil
            }
            warning=error
            if !loaded && !denied{revealError(error)}
        }
        busy=nil;paused=false
    }
    func pause(){
        guard canPause else{return}
        paused.toggle();token.pause(paused)
    }
    func stop(){
        token.cancel();generation+=1
        if busy == .scan {
            if scanned{abandon()}
            else{
                // A first scan shows what it has read so far.
                if let partial{publish(partial,state:.incomplete)}
                verification = .incomplete;stopped=true;progress=nil;partial=nil
                events=nil;pending=Changes();changed=false;access.end()
            }
        }
        busy=nil;paused=false
    }
    func rescan(_ local:Bool=false){
        guard !scanRoot.isEmpty else{choose();return}
        var delta:Changes?
        // The rest of the result is kept only while it is being watched. A result from an earlier session has to be read completely.
        if local && loaded && directory>0 && events != nil && (verification == .verified || verification == .incomplete){
            var c=Changes()
            let path=tree.path(directory)
            c.add(path,0);c.deep=path
            delta=c
        }
        live=true
        scan(scanRoot,keep:true,changes:delta)
    }
    func shutdown(){
        #if DEBUG
        fixture=nil
        #endif
        analysis.stop();stop();access.end();events=nil;kept=[];searchTask?.cancel()
    }
}
