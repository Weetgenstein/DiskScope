#if DEBUG
import AppKit
/// Measures the real window with generated folders. Scripts/measure.sh starts it in an optimized build.
/// Only folders below /private/tmp are accepted, and nothing is changed in them.
@MainActor enum Measure{
    nonisolated private static func value(_ key:String)->String?{
        let a=ProcessInfo.processInfo.arguments
        return a.firstIndex(of:key).flatMap{a.indices.contains($0+1) ? a[$0+1]:nil}
    }
    nonisolated static var cacheFolder:URL?{value("--measure-cache").flatMap{$0.hasPrefix("/private/tmp/DiskScope-") ? URL(fileURLWithPath:$0):nil}}
    /// A measured scan starts without an earlier result.
    nonisolated static var scans:Bool{value("--measure-root") != nil}
    private static var log=[String](),shown=[Double]()
    private static func note(_ text:String){log.append(text)}
    static var created=0.0
    static func mark(){created=age}
    /// Seconds since the kernel started this process.
    private static var age:Double{
        var info=kinfo_proc(),size=MemoryLayout<kinfo_proc>.size,mib=[CTL_KERN,KERN_PROC,KERN_PROC_PID,getpid()]
        sysctl(&mib,4,&info,&size,nil,0)
        let start=info.kp_proc.p_un.__p_starttime
        return Date().timeIntervalSince1970-Double(start.tv_sec)-Double(start.tv_usec)/1e6
    }
    private static func usage()->(memory:Double,peak:Double,cpu:Double){
        var info=rusage_info_v4()
        _=withUnsafeMutablePointer(to:&info){p in p.withMemoryRebound(to:rusage_info_t?.self,capacity:1){proc_pid_rusage(getpid(),RUSAGE_INFO_V4,$0)}}
        var base=mach_timebase_info();mach_timebase_info(&base)
        return (Double(info.ri_phys_footprint)/1e6,Double(info.ri_lifetime_max_phys_footprint)/1e6,Double(info.ri_user_time+info.ri_system_time)*Double(base.numer)/Double(base.denom)/1e9)
    }
    private static func memory(_ name:String){let u=usage();note(String(format:"%@ footprintMB=%.0f peakMB=%.0f",name,u.memory,u.peak))}
    private static func find<T:NSView>(_ view:NSView?,_ type:T.Type)->T?{
        guard let view else{return nil}
        if let found=view as? T{return found}
        for v in view.subviews{if let found=find(v,type){return found}}
        return nil
    }
    private static var window:NSWindow?{NSApp.windows.first{$0.isVisible && $0.contentView != nil && $0.frame.width>500}}
    private static var strip:ColumnStrip?{find(window?.contentView,ColumnStrip.self)}
    @discardableResult private static func until(_ limit:Double,_ done:()->Bool)async->Bool{
        let end=ProcessInfo.processInfo.systemUptime+limit
        while !done(){if ProcessInfo.processInfo.systemUptime>end{return false};try? await Task.sleep(for:.microseconds(300))}
        return true
    }
    private static func spread(_ name:String,_ ms:[Double]){
        let s=ms.sorted();guard let last=s.last else{return}
        note(String(format:"%@ n=%d medianMs=%.1f p95Ms=%.1f maxMs=%.1f",name,s.count,s[s.count/2],s[min(s.count-1,s.count*95/100)],last))
    }
    /// Time from choosing a folder until its rows are in the table and drawn.
    private static func visit(_ m:Workspace,_ id:Int)async->Double{
        let start=ProcessInfo.processInfo.systemUptime,rows=m.listing.children(id,m.tree).count,spent=ProcessInfo.processInfo.systemUptime-start
        m.select([id])
        await until(10){strip?.columns.last.map{$0.parentID==id && $0.table.numberOfRows==rows && $0.ids.count==rows} ?? false}
        shown.append((ProcessInfo.processInfo.systemUptime-start-spent)*1000)
        window?.displayIfNeeded()
        return (ProcessInfo.processInfo.systemUptime-start-spent)*1000
    }
    static func start(_ m:Workspace)->Bool{
        guard let mode=value("--measure"),let report=value("--measure-report"),report.hasPrefix("/private/tmp/DiskScope-") else{return false}
        let root=value("--measure-root")
        guard root?.hasPrefix("/private/tmp/DiskScope-") ?? true else{return false}
        Task{
            note(String(format:"modelLaunch seconds=%.3f modelCreated seconds=%.3f",age,created))
            await until(20){window != nil};window?.displayIfNeeded()
            note(String(format:"window seconds=%.3f",age))
            switch mode{
            case "cached":
                await until(60){m.loaded && strip?.columns.first?.ids.isEmpty==false};window?.displayIfNeeded()
                note(String(format:"cachedResults seconds=%.3f items=%d verification=%@",age,m.tree.nodes.count,"\(m.verification)"));memory("cached")
            case "idle":break
            default:if let root{await scan(m,root,wide:mode=="wide")}
            }
            try? await Task.sleep(for:.seconds(Double(value("--measure-hold") ?? "") ?? 3))
            let a=usage(),from=ProcessInfo.processInfo.systemUptime
            try? await Task.sleep(for:.seconds(10))
            note(String(format:"idle cpuPercent=%.2f",(usage().cpu-a.cpu)/(ProcessInfo.processInfo.systemUptime-from)*100));memory("idle")
            try? (log.joined(separator:"\n")+"\n").write(toFile:report,atomically:true,encoding:.utf8)
            NSApp.terminate(nil)
        }
        return true
    }
    private static func scan(_ m:Workspace,_ root:String,wide:Bool)async{
        let stalls=Stalls();stalls.start()
        m.scan(root)
        await until(300){m.busy==nil && (m.verification == .verified || m.verification == .incomplete)}
        note(String(format:"scan files=%d folders=%d errors=%d seconds=%.2f",m.tree.files,m.tree.folders,m.tree.errors,m.tree.elapsed))
        stalls.stop();spread("mainThreadWaitDuringScan",stalls.values);memory("afterScan")
        if wide{await large(m);return}
        // One folder per level and branch, chosen evenly.
        let folders=m.tree.nodes.indices.filter{$0>0 && m.tree.nodes[$0].info.folder && m.tree.nodes[$0].first>=0}
        var times=[Double]()
        let rounds=Int(value("--measure-visits") ?? "") ?? 60
        for k in 0..<rounds{times.append(await visit(m,folders[k*(folders.count-1)/max(1,rounds-1)]))}
        spread("folderSwitch",times);spread("folderSwitch rows ready",shown)
        // The usual step: from a folder to one of its siblings, which replaces one column.
        if let inner=folders.first(where:{m.tree.nodes[m.tree.nodes[$0].first].info.regular}),case let parent=m.tree.nodes[inner].parent{
            let near=m.tree.children(parent).filter{m.tree.nodes[$0].info.folder}
            times=[];_=await visit(m,near[0])
            for k in 0..<60{times.append(await visit(m,near[(k+1)%near.count]))}
            spread("siblingFolderSwitch",times)
        }
        for panel in [Panel.treemap,.sunburst]{
            m.switchPanel(.columns);await until(5){strip != nil}
            m.select([0]);m.switchPanel(panel)
            let start=ProcessInfo.processInfo.systemUptime
            await until(20){find(window?.contentView,MapCanvas.self)?.shapes.isEmpty==false};window?.displayIfNeeded()
            note(String(format:"%@ seconds=%.3f",panel.rawValue,ProcessInfo.processInfo.systemUptime-start))
        }
        m.switchPanel(.columns);m.select([0])
        let start=ProcessInfo.processInfo.systemUptime;m.query="resource-description-77";m.filter()
        await until(30){!m.filtering}
        note(String(format:"search matches=%d seconds=%.3f",m.resultIDs.count,ProcessInfo.processInfo.systemUptime-start))
        m.query="";m.filter()
        // The same update path as live changes, repeated, to see whether memory keeps growing.
        for _ in 0..<5{
            var c=Changes();c.add(m.tree.path(folders[folders.count/2]),0)
            let before=m.tree.version
            m.scan(root,keep:true,changes:c)
            await until(60){m.busy==nil && m.tree.version != before}
            // Live updates are at least 1.1 seconds apart.
            try? await Task.sleep(for:.milliseconds(1100))
        }
        note(String(format:"incremental seconds=%.3f",m.tree.elapsed));memory("afterUpdates")
        if value("--measure-hold") != nil{return}
        m.rescan();await until(1){m.busy != nil}
        var phases=[String:Double]()
        await until(300){let u=usage().memory,k=m.busy.map{"\($0)"} ?? "done";phases[k]=max(phases[k] ?? 0,u);return m.busy==nil}
        note("rescanPeaks "+phases.sorted{$0.key<$1.key}.map{String(format:"%@=%.0f",$0.key,$0.value)}.joined(separator:" "));try? await Task.sleep(for:.seconds(1));memory("afterRescan")
    }
    private static func large(_ m:Workspace)async{
        guard let id=m.tree.nodes.indices.dropFirst().first(where:{m.tree.nodes[$0].info.folder}) else{return}
        note(String(format:"wideFolder open ms=%.0f",await visit(m,id)))
        for order in Order.allCases{
            m.listing.order=order
            let wanted=m.listing,start=ProcessInfo.processInfo.systemUptime
            await until(20){strip?.columns.last.map{$0.listing==wanted && $0.ids.count>=100_000} ?? false}
            note(String(format:"wideFolder sort=%@ ms=%.0f","\(order)",(ProcessInfo.processInfo.systemUptime-start)*1000))
        }
        guard let column=strip?.columns.last else{return}
        var frames=[Double]()
        for k in 0..<240{
            let start=ProcessInfo.processInfo.systemUptime
            column.table.scrollRowToVisible(k%2==0 ? k*400:k*400+30)
            column.layoutSubtreeIfNeeded();window?.displayIfNeeded()
            frames.append((ProcessInfo.processInfo.systemUptime-start)*1000)
            try? await Task.sleep(for:.milliseconds(1))
        }
        spread("wideFolder scrollFrame",frames)
        var picks=[Double]()
        for k in 0..<30{
            let start=ProcessInfo.processInfo.systemUptime
            column.table.selectRowIndexes(IndexSet(integer:k*3000),byExtendingSelection:false)
            await Task.yield();window?.layoutIfNeeded();window?.displayIfNeeded()
            picks.append((ProcessInfo.processInfo.systemUptime-start)*1000)
        }
        spread("wideFolder select",picks)
    }
}
/// Asks the main thread to answer every few milliseconds and keeps how long it took.
private final class Stalls:@unchecked Sendable{
    private let lock=NSLock()
    private var active=true,list=[Double]()
    var values:[Double]{lock.withLock{list}}
    func stop(){lock.withLock{active=false}}
    func start(){
        Thread.detachNewThread{[self] in
            while lock.withLock({active}){
                let start=ProcessInfo.processInfo.systemUptime,done=DispatchSemaphore(value:0)
                DispatchQueue.main.async{done.signal()}
                done.wait()
                let ms=(ProcessInfo.processInfo.systemUptime-start)*1000
                lock.withLock{list.append(ms)}
                usleep(4000)
            }
        }
    }
}
#endif
