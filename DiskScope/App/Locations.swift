import Foundation
struct ScanProgress:Equatable{var files=0,folders=0,seconds=0.0}
/// The last time a result was read. Changes up to then arrive a little later and are already part of it.
struct LastRead{
    var id:UInt64=0
    /// Nil after a complete scan.
    var changes:Changes?
    func unread(_ c:Changes,_ access:ScanAccess)->Changes{
        var rest=c
        rest.ids=[:]
        rest.paths=c.paths.filter{p in
            if let at=c.ids[p],at<=id,changes.map({$0.covers(p)}) ?? true{return false}
            return access.accepts(p)
        }
        return rest
    }
}
/// A finished scan that is not on screen. It stays in memory until the app quits, and changes to it are still noted.
struct KeptScan{
    var tree:Tree,verification:Verification,access:ScanAccess,events:Events?,pending:Changes,lastRead:LastRead
    var live:Bool,warning:String?,free:Int64?,diskSize:Int64?,results:AnalysisCenter.Results
}
extension Workspace{
    /// A folder whose contents belong to a result. Other disks are listed in it, but not read.
    static func entry(_ t:Tree,_ path:String)->Int?{
        guard let id=t.lookup(path),let a=t.item(id),a.info.folder,!a.excluded,!a.placeholder,!a.pending,!a.deferred,a.info.error==0 || a.info.denied else{return nil}
        return id
    }
    /// Opens a location from the sidebar. It is scanned only if no result of this session includes it.
    func visit(_ path:String){
        let place=aliases[path] ?? path
        if busy == .scan && !scanned && scanRoot==place{return}
        if scanned,let id=Self.entry(tree,place){
            // An ejected disk may be back as another one, so nothing of the earlier result is used.
            if pending.gone{scan(path)}else{reach(id)}
            return
        }
        kept.removeAll{$0.pending.gone && Self.entry($0.tree,place) != nil}
        if let k=kept.firstIndex(where:{Self.entry($0.tree,place) != nil}){
            bring(k)
            if let id=Self.entry(tree,place){reach(id)}
        }else{scan(path)}
    }
    private func reach(_ id:Int){
        show(id)
        let path=tree.path(id)
        guard tree.nodes[id].info.denied,busy != .scan else{return}
        access.retry(path)
        var c=Changes();c.add(path,0);c.deep=path
        scan(scanRoot,keep:true,changes:c,background:true)
    }
    /// The sidebar location that contains the folder on screen.
    func place(in all:[DiskLocation])->String?{
        func inside(_ path:String,_ folder:String)->Bool{path==folder || path.hasPrefix(folder=="/" ? "/":folder+"/")}
        guard !scanRoot.isEmpty else{return nil}
        let here=loaded ? tree.path(directory):scanRoot
        return all.map(\.path).filter{inside($0,scanRoot) && inside(here,$0)}.max{$0.count<$1.count}
    }
    func clearView(){
        canvas=0;visible.current=nil;activeColumn=0
        selected=[];totals=Totals();query="";resultIDs=[];panel = .columns
        back=[];forward=[];progress=nil;partial=nil;interrupted=nil
    }
    /// A scan that replaces a finished result ended early. That result is still on screen and what it lacks is still known.
    func abandon(){
        if let interrupted{pending.merge(interrupted.changes);access=interrupted.access;changed = !pending.isEmpty}
        interrupted=nil
    }
    /// Keeps the result on screen for later, unless another one includes it.
    func setAside(before next:String){
        kept.removeAll{$0.tree.root==next}
        guard scanned,loaded,tree.root != next,!kept.contains(where:{k in Self.entry(k.tree,tree.root).map{!k.tree.nodes[$0].info.denied} ?? false}) else{return}
        kept.append(KeptScan(tree:tree,verification:verification,access:access,events:events,pending:pending,lastRead:lastRead,live:live,warning:warning,free:free,diskSize:diskSize,results:analysis.results))
    }
    private func bring(_ k:Int){
        let next=kept.remove(at:k)
        // Saving the index of the earlier result may go on.
        if busy == .scan{token.cancel()}
        abandon();setAside(before:next.tree.root)
        generation+=1;busy=nil;paused=false;stopped=false;failed=false
        analysis.clear();clearView();tree=Tree(root:"")
        scanRoot=next.tree.root;access=next.access;events=next.events;pending=next.pending;lastRead=next.lastRead;live=next.live
        warning=next.warning;free=next.free;diskSize=next.diskSize;scanned=true;changed = !pending.isEmpty
        publish(next.tree,state:next.verification)
        analysis.results=next.results
    }
    /// After items were moved to the Trash, reads only the folders they were in. Other changes stay noted.
    func refresh(_ paths:[String],in root:String){
        var c=Changes()
        for p in paths{c.add(p,0)}
        guard scanRoot==root else{
            if let k=kept.firstIndex(where:{$0.tree.root==root}){kept[k].pending.merge(c)}
            return
        }
        guard busy != .scan else{pending.merge(c);changed=true;return}
        guard scanned,events != nil else{rescan();return}
        // The Trash grows by the same amount if it is part of the result.
        var bins=[FileManager.default.homeDirectoryForCurrentUser.path+"/.Trash"]
        for p in paths{
            let parts=p.split(separator:"/",maxSplits:2)
            if parts.count>1,parts[0]=="Volumes"{bins.append("/Volumes/\(parts[1])/.Trashes/\(getuid())")}
        }
        for bin in bins{if let id=tree.lookup(bin),tree.nodes[id].info.error==0{c.paths.insert(tree.path(id))}}
        scan(scanRoot,keep:true,changes:c,background:true)
    }
}
