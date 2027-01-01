import Foundation
final class Control: @unchecked Sendable {
    private let lock=NSCondition()
    private var stopped=false, paused=false
    func pause(_ p:Bool){lock.lock();paused=p;lock.broadcast();lock.unlock()}
    func cancel(){lock.lock();stopped=true;lock.broadcast();lock.unlock()}
    var cancelled:Bool{lock.lock();defer{lock.unlock()};return stopped}
    func ready()->Bool {lock.lock();defer{lock.unlock()};while paused && !stopped {lock.wait()};return !stopped}
}
private final class Batch: @unchecked Sendable {
    let parent:Int,control:Control
    var entries=[Item](),error:Int32=0
    var fresh=true
    /// Set when the folder behind the path has another identity than its listing said.
    var actual:DSInfo?
    /// Files with several links that changed here. Their other links can be in folders that are not read again.
    /// Holds what was read, or nil if only a link that is gone is known.
    var linked=[UInt64:DSInfo?]()
    init(_ parent:Int,_ control:Control){self.parent=parent;self.control=control}
    func findChangedLinks(_ old:Tree,_ folder:Int?){
        var before=[String:DSInfo](),child=folder.map{old.nodes[$0].first} ?? -1
        while child>=0{let n=old.nodes[child];if n.info.regular && n.info.links>1{before[n.name]=n.info};child=n.next}
        for e in entries where e.info.regular{
            let previous=before.removeValue(forKey:e.name)
            guard e.info.links>1 || previous != nil,previous?.same(e.info) != true else{continue}
            linked[e.info.ino]=e.info
            if let previous,linked[previous.ino]==nil{linked.updateValue(nil,forKey:previous.ino)}
        }
        // A removed link lowers the count of the others.
        for gone in before.values where linked[gone.ino]==nil{linked.updateValue(nil,forKey:gone.ino)}
    }
    func list(_ path:String,_ info:DSInfo,_ method:Int32){
        if method==2 {
            do {for name in try FileManager.default.contentsOfDirectory(atPath:path) {
                guard control.ready() else{return}
                entries.append(Item(name:name,info:ds_info(path+"/"+name),parent:parent))
            }}catch{self.error=EIO}
            return
        }
        let status=ds_list(path,info,method,Unmanaged.passUnretained(self).toOpaque()){ptr,n,info in
            guard let ptr,let n else{return 1}
            let batch=Unmanaged<Batch>.fromOpaque(ptr).takeUnretainedValue()
            if batch.entries.count%128==0 && !batch.control.ready(){return 1}
            guard let name=String(validatingCString:n) else {batch.error=EILSEQ;return 0}
            batch.entries.append(Item(name:name,info:info,parent:batch.parent));return 0
        }
        if status != 0 {error=status}
    }
}
enum ScanFailure:Error {case invalidRoot(Int32), cancelled}
/// Reads folders on a fixed number of threads. Results are merged by the caller, which owns the tree.
private final class ReaderPool: @unchecked Sendable {
    struct Job{let id:Int,path:String,info:DSInfo}
    private let lock=NSCondition()
    private var jobs=[Job](),results=[(Job,Batch)](),open=0,closed=false
    /// Finished folders wait here for merging. The limit keeps memory bounded if merging falls behind.
    private let backlog=256
    func add(_ new:[Job]){
        guard !new.isEmpty else{return}
        lock.lock();jobs+=new;open+=new.count;lock.broadcast();lock.unlock()
    }
    func close(){lock.lock();closed=true;jobs.removeAll();lock.broadcast();lock.unlock()}
    private func take()->Job?{
        lock.lock();defer{lock.unlock()}
        while !closed && (jobs.isEmpty || results.count>=backlog){lock.wait()}
        return closed ? nil:jobs.popLast()
    }
    /// Every finished folder, or an empty list when the scan is complete or cancelled.
    /// A reader can be stuck in the system, for example behind a permission prompt. Cancelling does not wait for it.
    func finished(_ control:Control)->[(Job,Batch)]{
        lock.lock();defer{lock.unlock()}
        while results.isEmpty && open>0{
            if control.cancelled{return []}
            _=lock.wait(until:Date(timeIntervalSinceNow:0.1))
        }
        let ready=results;results.removeAll(keepingCapacity:true);open-=ready.count
        lock.broadcast();return ready
    }
    func work(_ read:(Job)->Batch){
        while let job=take(){
            let batch=read(job)
            lock.lock();results.append((job,batch));lock.broadcast();lock.unlock()
        }
    }
}
struct Scanner {
    var control=Control()
    var method:Int32=0
    /// Folder reads mostly wait for the file system, so more threads than cores help on local disks.
    var workers=max(4,ProcessInfo.processInfo.activeProcessorCount*2)
    var skip:String?=nil
    var denied:Set<String>=[]
    /// Identity of the folder an automatic update belongs to. Another disk or folder at the same path is not accepted.
    var expected:DSInfo?=nil
    /// The result on screen during a full rescan. Its file names are shared with the new result instead of being stored twice.
    var names:Tree?=nil
    /// The folder shown to the user, kept in progress snapshots.
    var visible:(()->String?)?=nil
    /// A folder whose whole content is read again during an update.
    var deep:String?=nil
    private static func expectedItems(_ path:String)->Int{
        var s=statfs()
        guard statfs(path,&s)==0,s.f_files>s.f_ffree else{return 0}
        return Int(min(5_000_000,s.f_files-s.f_ffree))
    }
    func scan(_ raw:String,reuse old:Tree?=nil,dirty:Set<String>=[],progress:((Tree)->Void)?=nil)throws->Tree {
        let start=ProcessInfo.processInfo.systemUptime
        guard !denied.contains(raw) else{throw ScanFailure.invalidRoot(EACCES)}
        let initial=ds_info(raw)
        guard initial.error==0,!initial.link else{throw ScanFailure.invalidRoot(initial.link ? ELOOP:initial.error)}
        guard let resolved=realpath(raw,nil) else{throw ScanFailure.invalidRoot(errno)};defer{free(resolved)};let path=String(cString:resolved)
        let root=ds_info(path)
        guard root.folder,!root.cloud,!denied.contains(path) else{throw ScanFailure.invalidRoot(root.error)}
        if let expected,expected.dev != root.dev || expected.ino != root.ino{throw ScanFailure.invalidRoot(ESTALE)}
        var t=Tree(root:path)
        // Unused reserved pages cost no memory. Growing a large array in steps would copy it several times.
        t.nodes.reserveCapacity(max(old.map{$0.nodes.count+4096} ?? 0,Self.expectedItems(path)))
        _=t.add(Item(name:(path as NSString).lastPathComponent,info:root,parent:-1));t.nodes[0].pending=true
        let local=(try? URL(fileURLWithPath:path).resourceValues(forKeys:[.volumeIsLocalKey]).volumeIsLocal)==true
        let parallel=local ? max(1,workers):1
        var linked=[UInt64:DSInfo?]()
        var seen:Set<UInt64>=[root.ino],last=start,oldDirs=[UInt64:Int]()
        if let old,old.root==path,old.nodes.first?.info.ino==root.ino,old.nodes.first?.info.dev==root.dev {
            for i in old.nodes.indices where old.nodes[i].info.folder {oldDirs[old.nodes[i].info.ino]=i}
        }
        var namedDirs=[UInt64:Int]()
        if old==nil,let names{for i in names.nodes.indices where names.nodes[i].first>=0{namedDirs[names.nodes[i].info.ino]=i}}
        let names=names,named=namedDirs,skip=skip.map{DataVolume.name($0,in:path)}
        let pool=ReaderPool(),control=control,method=method,known=oldDirs
        if !oldDirs.isEmpty{t.origin=old?.version}
        // A changed folder also has new dates. They are listed in its parent, which may be unchanged itself.
        let deep=deep
        let above=Set(dirty.map{($0 as NSString).deletingLastPathComponent})
        let read: @Sendable (ReaderPool.Job)->Batch={ job in
            let b=Batch(job.id,control)
            guard control.ready() else{return b}
            if let old,let k=known[job.info.ino],!dirty.contains(job.path),deep.map({job.path==$0 || job.path.hasPrefix($0+"/")}) != true,old.nodes[k].info.same(job.info),!old.nodes[k].partial{
                var child=old.nodes[k].first
                let refresh=above.contains(job.path),base=job.path=="/" ? "/":job.path+"/"
                b.fresh=refresh
                while child>=0 {
                    if b.entries.count%256==0 && !control.ready(){return b}
                    let a=old.nodes[child];child=a.next
                    var info=a.info
                    if refresh && info.folder && dirty.contains(base+a.name){
                        info=ds_info(base+a.name)
                        if info.error==ENOENT{continue}
                    }
                    // Refused folders stay refused until the user asks again. Other errors are worth another look.
                    if info.folder && info.error != 0 && !info.denied{info.error=0;b.fresh=true}
                    b.entries.append(Item(name:a.name,info:info,parent:b.parent))
                }
            } else {
                b.list(job.path,job.info,method)
                if b.error==ESTALE{
                    // Firmlinks such as /Users are listed with their own inode but open the folder on the data volume.
                    // The same applies to a folder replaced since it was listed. Read what is there now.
                    let now=ds_info(job.path)
                    if now.folder,now.error==0,!now.cloud,now.dev==job.info.dev{
                        b.entries.removeAll();b.error=0;b.actual=now;b.list(job.path,now,method)
                    }
                }
                if let old,b.error==0{b.findChangedLinks(old,known[job.info.ino])}
                if let names,let k=named[job.info.ino]{
                    // Names up to 15 bytes are stored in the item itself.
                    var stored=Set<String>(),child=names.nodes[k].first
                    while child>=0{let n=names.nodes[child];if n.name.utf8.count>15{stored.insert(n.name)};child=n.next}
                    if !stored.isEmpty{for i in b.entries.indices{if let at=stored.firstIndex(of:b.entries[i].name),stored[at].utf8.elementsEqual(b.entries[i].name.utf8){b.entries[i].name=stored[at]}}}
                }
            }
            return b
        }
        for _ in 0..<parallel{
            let thread=Thread{pool.work(read)}
            thread.qualityOfService = .userInitiated;thread.stackSize=1<<20
            thread.start()
        }
        defer{pool.close()}
        pool.add([.init(id:0,path:path,info:root)])
        while true {
            let batches=pool.finished(control)
            guard control.ready() else{throw ScanFailure.cancelled}
            if batches.isEmpty{break}
            var found=[ReaderPool.Job]()
            for (job,b) in batches{
                if let actual=b.actual{
                    t.nodes[b.parent].info=actual;t.touched.insert(actual.ino)
                    guard seen.insert(actual.ino).inserted else{t.nodes[b.parent].info.error=ELOOP;t.nodes[b.parent].pending=false;continue}
                }
                if b.error != 0 {
                    t.nodes[b.parent].info.error=b.error
                    // The error is stored in the record kept by the folder above.
                    if t.nodes[b.parent].parent>=0{t.touched.insert(t.nodes[t.nodes[b.parent].parent].info.ino)}
                    if b.error==EACCES || b.error==EPERM {t.deniedPaths.insert(job.path)}
                }
                t.nodes[b.parent].pending=false
                linked.merge(b.linked){a,b in b ?? a}
                if b.fresh{t.touched.insert(job.info.ino)}
                let base=job.path=="/" ? "/" : job.path+"/"
                for a in b.entries {
                    if t.nodes.count%1024==0 && !control.ready(){throw ScanFailure.cancelled}
                    guard t.nodes.count<Int(Int32.max) else{throw ScanFailure.invalidRoot(EFBIG)}
                    let id=t.add(a),f=a.info
                    if f.denied {t.deniedPaths.insert(base+a.name);continue}
                    guard f.folder else{continue}
                    if !denied.isEmpty && denied.contains(base+a.name) {
                        t.nodes[id].info.error=EACCES;t.deniedPaths.insert(base+a.name);continue
                    }
                    if f.dev != root.dev {t.nodes[id].info.error=EXDEV;continue}
                    if a.placeholder {continue}
                    // Everything on the data volume is reached through firmlinks. Entering it here would count it twice.
                    if base+a.name=="/System/Volumes/Data" || base+a.name==skip {t.nodes[id].excluded=true;continue}
                    guard seen.insert(f.ino).inserted else{t.nodes[id].info.error=ELOOP;continue}
                    t.nodes[id].pending=true
                    found.append(.init(id:id,path:base+a.name,info:f))
                }
            }
            pool.add(found)
            let now=ProcessInfo.processInfo.systemUptime
            if let progress,now-last>max(0.40,(now-start)*0.1) {
                t.aggregate();t.elapsed=now-start
                progress(t.outline(depth:t.nodes.count<50_000 ? 64:3,open:visible?()));last=ProcessInfo.processInfo.systemUptime
            }
        }
        if !linked.isEmpty{
            for i in t.nodes.indices where t.nodes[i].info.regular && linked[t.nodes[i].info.ino] != nil{
                guard control.ready() else{throw ScanFailure.cancelled}
                let known=t.nodes[i].info
                var now=ds_info(t.path(i))
                guard now.error==0,now.ino==known.ino,now.dev==known.dev,!known.same(now) else{continue}
                // A listing also counts resource forks, so its sizes are kept where they still apply.
                if let read=linked[known.ino] ?? nil,read.same(now){now=read}
                else if known.modified==now.modified{now.size=known.size;now.disk=known.disk}
                t.nodes[i].info=now
                if t.nodes[i].parent>=0{t.touched.insert(t.nodes[t.nodes[i].parent].info.ino)}
            }
        }
        guard t.nodes[0].info.denied || ds_info(path).ino==root.ino else{throw ScanFailure.invalidRoot(ESTALE)}
        t.aggregate(); t.elapsed=ProcessInfo.processInfo.systemUptime-start;return t
    }
}
