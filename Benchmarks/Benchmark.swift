import Foundation
/// Measures the real scanner, tree and index. Generated files live only in an empty folder under /private/tmp.
@main struct Benchmark {
    static func main() throws {
        guard ds_no_hydration()==0 else{throw POSIXError(.EPERM)}
        let args=Array(CommandLine.arguments.dropFirst())
        func value(_ key:String)->String?{args.firstIndex(of:key).flatMap{args.indices.contains($0+1) ? args[$0+1]:nil}}
        if let root=value("--create"){
            try create(root,count:Int(value("--count") ?? "") ?? 30000);return
        }
        if let root=value("--index"){try index(root);return}
        if let root=value("--cancel"){try cancel(root);return}
        if let root=args.first,root.hasPrefix("/"){
            // A real path is always metadata-only. Never create or remove anything in it.
            for _ in 0..<(args.contains("--repeat") ? 2:1){try measure(root:root,method:Int32(value("--method") ?? "") ?? 0,expected:value("--expect").flatMap(Int.init))}
            return
        }
        // Default: compare the directory reading methods on one small generated folder.
        let fm=FileManager.default,root="/private/tmp/DiskScope-bench-"+UUID().uuidString
        try fm.createDirectory(atPath:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer{do{try fm.removeItem(atPath:root)}catch{print("Temporary cleanup failed",error)}}
        let count=min(200_000,max(1,Int(args.first ?? "") ?? 30000))
        try create(root,count:count)
        for m:Int32 in [0,1,2,2,1,0]{try measure(root:root,method:m,expected:count)}
    }
    /// A project-like layout: nested folders, mixed name lengths and one file in four with content.
    static func create(_ raw:String,count:Int)throws{
        guard let resolved=realpath(raw,nil) else{throw POSIXError(.ENOENT)}
        let root=String(cString:resolved);free(resolved)
        let visible=try FileManager.default.contentsOfDirectory(atPath:root).filter{!$0.hasPrefix(".")}
        guard root.hasPrefix("/private/tmp/DiskScope-bench-"),visible.isEmpty,(1...2_000_000).contains(count) else{
            print("Refused: choose an empty /private/tmp/DiskScope-bench-* folder");throw POSIXError(.EINVAL)
        }
        let perFolder=20,folders=(count+perFolder-1)/perFolder,groups=(folders+999)/1000
        let failed=Control(),start=ProcessInfo.processInfo.systemUptime
        let content=[UInt8](repeating:0x5a,count:12000)
        DispatchQueue.concurrentPerform(iterations:groups){ g in
            let base=root+"/group-\(g)"
            guard mkdir(base,0o700)==0 else{failed.cancel();return}
            for d in g*1000..<min(folders,(g+1)*1000){
                let branch=base+"/section-\(d%1000/50)"
                if d%50==0{mkdir(branch,0o700)}
                let path=branch+"/component-\(d)"
                guard mkdir(path,0o700)==0,failed.ready() else{failed.cancel();return}
                for i in d*perFolder..<min(count,(d+1)*perFolder){
                    let name=i%3==0 ? "i\(i).js":"resource-description-\(i).json"
                    let fd=open(path+"/"+name,O_WRONLY|O_CREAT|O_EXCL,0o600)
                    guard fd>=0 else{failed.cancel();return}
                    if i%4==0{
                        let n=500+i%11000
                        if write(fd,content,n) != n{failed.cancel()}
                    }
                    close(fd)
                }
            }
        }
        guard failed.ready() else{throw POSIXError(.EIO)}
        print(String(format:"created files=%d seconds=%.1f",count,ProcessInfo.processInfo.systemUptime-start))
    }
    static func memory()->String{
        var info=rusage_info_v4()
        let ok=withUnsafeMutablePointer(to:&info){p in
            p.withMemoryRebound(to:rusage_info_t?.self,capacity:1){proc_pid_rusage(getpid(),RUSAGE_INFO_V4,$0)}
        }
        guard ok==0 else{return "footprint=unavailable"}
        return String(format:"footprintMB=%.0f peakFootprintMB=%.0f",Double(info.ri_phys_footprint)/1e6,Double(info.ri_lifetime_max_phys_footprint)/1e6)
    }
    static func timed<T>(_ name:String,_ work:()throws->T)rethrows->T{
        let start=ProcessInfo.processInfo.systemUptime
        let result=try work()
        print(String(format:"%@ seconds=%.3f ",name,ProcessInfo.processInfo.systemUptime-start)+memory());fflush(stdout)
        return result
    }
    static func measure(root:String,method:Int32,expected:Int?) throws {
        var snapshots=0
        var scanner=Scanner(method:method)
        if let n=ProcessInfo.processInfo.environment["SCAN_WORKERS"].flatMap(Int.init){scanner.workers=n}
        let t=try scanner.scan(root){_ in snapshots+=1}
        print(String(format:"scan method=%d files=%d dirs=%d errors=%d denied=%d seconds=%.3f logical=%lld allocated=%lld snapshots=%d ",method,t.files,t.folders,t.errors,t.denied,t.elapsed,t.nodes[0].logical,t.nodes[0].allocated,snapshots)+memory());fflush(stdout)
        if CommandLine.arguments.contains("--errors"){
            for i in t.nodes.indices where t.nodes[i].info.error != 0 || t.nodes[i].excluded{print(t.nodes[i].info.error,String(cString:strerror(t.nodes[i].info.error)),t.path(i))}
        }
        if let expected,t.files != expected || t.errors>0 {throw POSIXError(.EIO)}
    }
    static func index(_ root:String)throws{
        let folder=URL(fileURLWithPath:"/private/tmp/DiskScope-bench-index-"+UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let cache=Cache(folder:folder)
        let t=try timed("scan"){try Scanner().scan(root)}
        try timed("indexSave"){try cache.update(t,Control())}
        let size=(try? FileManager.default.attributesOfItem(atPath:cache.file)[.size] as? Int) ?? 0
        print("indexBytes=\(size)")
        _=timed("indexSummary"){cache.summary()}
        let loaded=try timed("indexLoad"){try cache.connect().load(root)}
        guard let loaded,loaded.nodes.count==t.nodes.count,loaded.nodes[0].allocated==t.nodes[0].allocated else{throw IndexFailure.invalid}
        let dirty=t.path(t.nodes.count-1)
        let next=try timed("incrementalScan"){try Scanner().scan(root,reuse:loaded,dirty:[(dirty as NSString).deletingLastPathComponent])}
        try timed("indexUpdate"){try cache.update(next,Control())}
        let sorted=timed("sortAllRows"){Listing().sort(Array(next.nodes.indices.dropFirst()),next)}
        guard sorted.count==next.nodes.count-1 else{throw IndexFailure.invalid}
    }
    static func cancel(_ root:String)throws{
        let control=Control(),done=DispatchSemaphore(value:0)
        DispatchQueue.global().async{_=try? Scanner(control:control).scan(root);done.signal()}
        Thread.sleep(forTimeInterval:0.4)
        timed("cancel"){control.cancel();done.wait()}
    }
}
