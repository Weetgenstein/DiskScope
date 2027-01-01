import Foundation
import CoreServices
struct Changes:Sendable {
    var all=false,paths=Set<String>()
    /// A folder to read again with everything inside it.
    var deep:String?
    mutating func add(_ path:String,_ flags:UInt32){
        let loss=kFSEventStreamEventFlagMustScanSubDirs|kFSEventStreamEventFlagUserDropped|kFSEventStreamEventFlagKernelDropped|kFSEventStreamEventFlagEventIdsWrapped|kFSEventStreamEventFlagRootChanged|kFSEventStreamEventFlagMount|kFSEventStreamEventFlagUnmount
        if flags & UInt32(loss) != 0 || paths.count>4096 {all=true;return}
        paths.insert(path);paths.insert((path as NSString).deletingLastPathComponent)
    }
}
final class Events {
    private var stream:FSEventStreamRef?
    private let deliver:(Changes)->Void
    init?(_ root:String,skip own:String,receive:@escaping(Changes)->Void){
        let skip=DataVolume.short(own)
        deliver={changes in
            var c=changes
            c.paths=c.paths.filter{let p=DataVolume.short($0);return !p.hasPrefix(skip+"/") && p != skip}
            // The system reports the short names, also for a folder opened through the data volume.
            if DataVolume.contains(root){c.paths=Set(c.paths.map(DataVolume.long))}
            if c.all || !c.paths.isEmpty {receive(c)}
        }
        var ctx=FSEventStreamContext(version:0,info:Unmanaged.passUnretained(self).toOpaque(),retain:nil,release:nil,copyDescription:nil)
        stream=FSEventStreamCreate(nil,{_,ctx,count,raw,flags,_ in
            guard let ctx else{return}
            let me=Unmanaged<Events>.fromOpaque(ctx).takeUnretainedValue()
            let paths=raw.assumingMemoryBound(to:UnsafePointer<CChar>.self)
            var batch=Changes()
            for i in 0..<count {batch.add(String(cString:paths[i]),flags[i])}
            me.deliver(batch)
        },&ctx,[root] as CFArray,FSEventStreamEventId(kFSEventStreamEventIdSinceNow),0.55,UInt32(kFSEventStreamCreateFlagWatchRoot|kFSEventStreamCreateFlagFileEvents))
        guard let stream else{return nil}
        FSEventStreamSetDispatchQueue(stream,.main)
        guard FSEventStreamStart(stream) else{FSEventStreamInvalidate(stream);FSEventStreamRelease(stream);self.stream=nil;return nil}
    }
    deinit{if let stream {FSEventStreamStop(stream);FSEventStreamInvalidate(stream);FSEventStreamRelease(stream)}}
}
