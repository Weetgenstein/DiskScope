import SwiftUI
extension Workspace {
    func remember(){
        guard loaded else{return}
        if back.last != current {back.append(current)}
        if back.count>200 {back.removeFirst()}
        forward=[]
    }
    func go(_ direction:Int){
        let target:Destination?
        if direction<0 {target=back.popLast();if target != nil{forward.append(current)}}
        else {target=forward.popLast();if target != nil{back.append(current)}}
        guard let target else{return}
        query="";panel=target.panel
        select([tree.lookup(target.path) ?? 0],record:false)
        filter()
    }
    func select(_ ids:[Int],record:Bool=true){
        guard loaded,ids.allSatisfy({tree.nodes.indices.contains($0)}) else{return}
        let next=ids==[0] ? []:ids
        if next==selected{return}
        if record{remember()}
        selected=next
        visible.current=next.first.map{tree.path($0)}
        // Keep the drawn folder while one of its items is highlighted. Otherwise follow the selection.
        if !Panel.drawn.contains(panel) || !tree.nodes.indices.contains(canvas) || next.isEmpty || !next.allSatisfy({$0 != canvas && tree.below($0,canvas)}){canvas=directory}
        activeColumn=max(0,tree.trail(focus).count-2)
        updateTotals()
    }
    func drill(_ id:Int) {
        guard tree.nodes.indices.contains(id) else{return}
        if tree.nodes[id].info.folder {select([id]);return}
        open(id)
    }
    func show(_ id:Int){
        remember();panel = .columns;query=""
        if tree.trail(id).contains(where:{tree.nodes[$0].hidden}){listing.hidden=true}
        select([id],record:false);filter();focusRequest+=1
    }
    func up(){
        if !query.isEmpty{query="";filter();return}
        guard focus>0 else{return}
        select([max(0,tree.nodes[focus].parent)]);focusRequest+=1
    }
    /// Opens a folder in Treemap or Sunburst.
    func enter(_ id:Int){
        guard tree.nodes.indices.contains(id),tree.nodes[id].info.folder else{return}
        remember();canvas=id;select([id],record:false);canvas=id
    }
    func leaveCanvas(){if canvas>0{enter(tree.nodes[canvas].parent)}}
    func updateTotals(){
        selectionToken+=1
        if !loaded {totals=Totals();return}
        let ids=selected.isEmpty ? [0]:selected
        if ids.count==1 {totals=tree.totalsForDisplay(ids);return}
        let t=tree,k=selectionToken
        Task.detached(priority:.userInitiated){[weak self] in
            let totals=t.totals(ids)
            await self?.assignTotals(totals,k)
        }
    }
    private func assignTotals(_ value:Totals,_ k:Int){if k==selectionToken{totals=value}}
    func switchPanel(_ next:Panel){
        if next != panel || !query.isEmpty {remember()}
        if Panel.drawn.contains(next) && !Panel.drawn.contains(panel){canvas=directory}
        query="";panel=next;filter()
    }
    func filter(){
        filterToken+=1;searchTask?.cancel()
        guard loaded,resultsMode else{resultIDs=[];filtering=false;return}
        let t=tree,mode=panel,listing=listing,k=filterToken,text=query,ext=typeFilter.lowercased(),limit=minimumMB
        filtering=true
        searchTask=Task.detached(priority:.userInitiated){ [weak self] in
            if !text.isEmpty{try? await Task.sleep(for:.milliseconds(180))}
            // Large scans are searched on all cores. Parts keep their order so results stay stable.
            let wanted=NameQuery(text),total=t.nodes.count,parts=max(1,min(ProcessInfo.processInfo.activeProcessorCount,total/20_000))
            let ids=await withTaskGroup(of:(Int,[Int]).self){group in
                for part in 0..<parts{
                    group.addTask{
                        var found=[Int]()
                        for i in max(1,total*part/parts)..<max(1,total*(part+1)/parts){
                            if i%512==0 && Task.isCancelled{break}
                            if Self.matches(t,i,query:wanted,mode:mode,listing:listing,ext:ext,limit:limit){found.append(i)}
                        }
                        return (part,found)
                    }
                }
                var all=[[Int]](repeating:[],count:parts)
                for await (part,found) in group{all[part]=found}
                return all.flatMap{$0}
            }
            if Task.isCancelled{return}
            let sorted=listing.sort(ids,t)
            await self?.results(sorted,k)
        }
    }
    nonisolated private static func matches(_ t:Tree,_ i:Int,query:NameQuery,mode:Panel,listing:Listing,ext:String,limit:Int)->Bool{
        let a=t.nodes[i]
        if !query.text.isEmpty{
            if !query.matches(a.name){return false}
        }else{
            switch mode{
            case .large:if !a.info.regular || listing.metric.value(a)<Int64(limit)*1000000{return false}
            case .caches:if a.parent<0 || !["Caches","Cache","Code Cache","GPUCache"].contains(t.nodes[a.parent].name){return false}
            case .issues:if a.info.error==0 || a.info.error==EXDEV{return false}
            default:return false
            }
        }
        if !ext.isEmpty && a.ext != ext{return false}
        return listing.hidden || mode == .issues || !t.trail(i).contains{$0 != 0 && t.nodes[$0].hidden}
    }
    private func results(_ ids:[Int],_ k:Int){if filterToken==k{resultIDs=ids;filtering=false}}
    func escape(){
        if !query.isEmpty {query="";filter()}
        else if busy != nil{stop()}
        else if resultsMode{switchPanel(.columns)}
        else{up()}
    }
}
/// Case-insensitive search in file names. Plain ASCII is compared byte by byte, everything else by the system's language rules.
struct NameQuery:Sendable{
    let text:String
    private let bytes:[UInt8]
    init(_ text:String){self.text=text;bytes=text.utf8.allSatisfy{$0<128} ? text.utf8.map(Self.lower):[]}
    private static func lower(_ c:UInt8)->UInt8{c>=65 && c<=90 ? c+32:c}
    func matches(_ name:String)->Bool{
        guard let first=bytes.first else{return name.localizedCaseInsensitiveContains(text)}
        let quick:Bool?=name.utf8.withContiguousStorageIfAvailable{b->Bool? in
            guard !b.contains(where:{$0>=128}) else{return nil}
            guard b.count>=bytes.count else{return false}
            for i in 0...(b.count-bytes.count) where Self.lower(b[i])==first{
                var k=1
                while k<bytes.count && Self.lower(b[i+k])==bytes[k]{k+=1}
                if k==bytes.count{return true}
            }
            return false
        } ?? nil
        return quick ?? name.localizedCaseInsensitiveContains(text)
    }
}
