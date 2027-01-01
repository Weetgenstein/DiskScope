import Foundation
import CoreServices
struct Changes:Sendable {
    /// Beyond this many folders a complete scan is the better choice.
    static let limit=20_000
    var all=false,paths=Set<String>()
    /// A folder to read again with everything inside it.
    var deep:String?
    /// The scanned folder itself was moved, deleted or ejected.
    var gone=false
    /// The system's number of the latest event for a path, to tell whether a scan started after it.
    var ids=[String:UInt64]()
    var isEmpty:Bool{!all && paths.isEmpty}
    mutating func add(_ path:String,_ flags:UInt32,_ id:UInt64?=nil){
        let loss=kFSEventStreamEventFlagMustScanSubDirs|kFSEventStreamEventFlagUserDropped|kFSEventStreamEventFlagKernelDropped|kFSEventStreamEventFlagEventIdsWrapped|kFSEventStreamEventFlagRootChanged|kFSEventStreamEventFlagMount|kFSEventStreamEventFlagUnmount
        if flags & UInt32(kFSEventStreamEventFlagRootChanged) != 0{gone=true}
        if flags & UInt32(loss) != 0 || paths.count>Self.limit {all=true;return}
        // Only folders are read again. A file that never was a folder is covered by the one it is in.
        let file=flags & UInt32(kFSEventStreamEventFlagItemIsFile) != 0 && flags & UInt32(kFSEventStreamEventFlagItemIsDir) == 0
        for p in file ? [(path as NSString).deletingLastPathComponent]:[path,(path as NSString).deletingLastPathComponent]{
            paths.insert(p)
            if let id{ids[p]=max(ids[p] ?? 0,id)}
        }
    }
    mutating func merge(_ other:Changes){
        all=all || other.all;gone=gone || other.gone;paths.formUnion(other.paths)
        if paths.count>Self.limit{all=true;paths=[]}
    }
    /// True if reading these changes again also reads this folder again.
    func covers(_ path:String)->Bool{all || paths.contains(path) || deep.map{path==$0 || path.hasPrefix($0+"/")}==true}
    /// Removes and returns what a scan of `other` is going to read.
    mutating func take(_ other:Changes?)->Changes{
        var taken=Changes()
        guard let other,!other.all else{taken=self;self=Changes();return taken}
        taken.paths=paths.filter(other.covers);paths.subtract(taken.paths)
        return taken
    }
}
final class Events {
    private var stream:FSEventStreamRef?
    private let deliver:(Changes)->Void
    /// The number of the latest event on this Mac so far.
    static var now:UInt64{FSEventsGetCurrentEventId()}
    /// Changes only lead to a note in the window, so they are collected for two seconds.
    init?(_ root:String,skip own:String,since:UInt64?=nil,receive:@escaping(Changes)->Void){
        let skip=DataVolume.short(own)
        deliver={changes in
            var c=changes
            c.paths=c.paths.filter{let p=DataVolume.short($0);return !p.hasPrefix(skip+"/") && p != skip}
            // The system reports the short names, also for a folder opened through the data volume.
            if DataVolume.contains(root){
                c.paths=Set(c.paths.map(DataVolume.long))
                c.ids=Dictionary(c.ids.map{(DataVolume.long($0.key),$0.value)},uniquingKeysWith:max)
            }
            if !c.isEmpty {receive(c)}
        }
        var ctx=FSEventStreamContext(version:0,info:Unmanaged.passUnretained(self).toOpaque(),retain:nil,release:nil,copyDescription:nil)
        stream=FSEventStreamCreate(nil,{_,ctx,count,raw,flags,ids in
            guard let ctx else{return}
            let me=Unmanaged<Events>.fromOpaque(ctx).takeUnretainedValue()
            let paths=raw.assumingMemoryBound(to:UnsafePointer<CChar>.self)
            var batch=Changes()
            for i in 0..<count {batch.add(String(cString:paths[i]),flags[i],ids[i])}
            me.deliver(batch)
        },&ctx,[root] as CFArray,since ?? FSEventStreamEventId(kFSEventStreamEventIdSinceNow),2,UInt32(kFSEventStreamCreateFlagWatchRoot|kFSEventStreamCreateFlagFileEvents))
        guard let stream else{return nil}
        FSEventStreamSetDispatchQueue(stream,.main)
        guard FSEventStreamStart(stream) else{FSEventStreamInvalidate(stream);FSEventStreamRelease(stream);self.stream=nil;return nil}
    }
    deinit{if let stream {FSEventStreamStop(stream);FSEventStreamInvalidate(stream);FSEventStreamRelease(stream)}}
}
