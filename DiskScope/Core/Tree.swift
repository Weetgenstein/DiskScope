import Foundation
extension DSInfo {
    var error:Int32{get{Int32(err)} set{err=Int16(truncatingIfNeeded:newValue)}}
    var folder: Bool { mode == S_IFDIR }
    var regular: Bool { mode == S_IFREG }
    var link: Bool { mode == S_IFLNK }
    var cloud: Bool { flags & 0x40000000 != 0 }
    var denied: Bool { error == EACCES || error == EPERM }
    func same(_ b: DSInfo) -> Bool {
        error == 0 && b.error == 0 && dev == b.dev && ino == b.ino && mode == b.mode && changed == b.changed && modified == b.modified && flags == b.flags
    }
}
struct Item: Sendable {
    var name: String
    var info: DSInfo
    // A folder has no size of its own, so its totals use the two size fields. 32-bit links keep an item below 100 bytes.
    var possible:Int64 = 0
    private var up:Int32, down:Int32 = -1, across:Int32 = -1
    private var marks:UInt8 = 0
    init(name:String,info:DSInfo,parent:Int){self.name=name;self.info=info;up=Int32(truncatingIfNeeded:parent)}
    var parent:Int{get{Int(up)} set{up=Int32(truncatingIfNeeded:newValue)}}
    var first:Int{get{Int(down)} set{down=Int32(truncatingIfNeeded:newValue)}}
    var next:Int{get{Int(across)} set{across=Int32(truncatingIfNeeded:newValue)}}
    var logical:Int64{get{info.size} set{info.size=newValue}}
    var allocated:Int64{get{info.disk} set{info.disk=newValue}}
    private func has(_ bit:UInt8)->Bool{marks & bit != 0}
    private mutating func mark(_ bit:UInt8,_ on:Bool){if on{marks|=bit}else{marks &= ~bit}}
    var partial:Bool{get{has(1)} set{mark(1,newValue)}}
    var pending:Bool{get{has(2)} set{mark(2,newValue)}}
    var excluded:Bool{get{has(4)} set{mark(4,newValue)}}
    /// Contents exist but were left out of a progress snapshot.
    var deferred:Bool{get{has(8)} set{mark(8,newValue)}}
    var hidden: Bool { name.hasPrefix(".") || info.flags & 0x8000 != 0 }
    var placeholder: Bool { info.cloud || name.hasSuffix(".icloud") }
}
struct Totals: Sendable {
    var logical:Int64 = 0, disk:Int64 = 0, upper:Int64 = 0
    var missing = false
}
struct Tree: Sendable {
    var root:String
    var nodes=ItemStore()
    var folders = 0, denied = 0, errors = 0
    var elapsed = 0.0
    var deniedPaths=Set<String>()
    /// Links a tree to the one it was updated from, so the index can store only the folders read again.
    var version=UUID(),origin:UUID?
    var touched=Set<UInt64>()
    /// Items counted but not included in a progress snapshot.
    var omitted = 0
    var files:Int {nodes.count+omitted-folders}
    func path(_ id:Int)->String {
        var i=id, parts:[String]=[]
        while i>0 {parts.append(nodes[i].name); i=nodes[i].parent}
        return parts.isEmpty ? root : (root == "/" ? "/" : root+"/")+parts.reversed().joined(separator:"/")
    }
    /// For views, which can be asked to refresh just after the result they were built from was replaced.
    func item(_ id:Int)->Item?{nodes.indices.contains(id) ? nodes[id]:nil}
    func children(_ id:Int)->[Int] {
        var i=nodes[id].first, result=[Int]()
        while i>=0 {result.append(i);i=nodes[i].next}
        return result
    }
    func lookup(_ raw:String)->Int? {
        guard !nodes.isEmpty else{return nil}
        let p=DataVolume.name(raw,in:root)
        if root==p{return 0}
        let prefix=root=="/" ? "/" : root+"/"
        guard p.hasPrefix(prefix) else{return nil}
        var i=0
        for n in p.dropFirst(prefix.count).split(separator:"/") {
            var j=nodes[i].first
            while j>=0 && nodes[j].name != n {j=nodes[j].next}
            guard j>=0 else{return nil};i=j
        }
        return i
    }
    mutating func add(_ entry:Item)->Int {
        let id=nodes.count,p=entry.parent
        nodes.append(entry)
        if p>=0 { nodes[id].next=nodes[p].first; nodes[p].first=id }
        if entry.info.folder {folders+=1}
        return id
    }
    // Accumulate each inode once per subtree. Subtract sibling overlap at the common ancestor.
    mutating func aggregate() {
        errors=0;denied=0
        var groups=[UInt64:[Int]]()
        for i in nodes.indices {
            let f=nodes[i].info
            nodes[i].partial=f.error != 0 || nodes[i].pending || (f.folder && nodes[i].placeholder)
            if f.error != 0 && f.error != EXDEV {errors+=1;if f.denied{denied+=1}}
            nodes[i].logical=f.folder ? 0 : max(0,f.size)
            nodes[i].allocated=f.folder || f.dev != nodes[0].info.dev ? 0 : max(0,f.disk)
            nodes[i].deferred=false
            nodes[i].possible=f.links>1 || nodes[i].placeholder || f.error != 0 ? 0 : nodes[i].allocated
            if !f.folder && f.links>1 && f.dev==nodes[0].info.dev {groups[f.ino,default:[]].append(i)}
        }
        for ids in groups.values {
            guard let first=ids.first else {continue}
            var covered=Set<Int>(), common=first
            let f=nodes[first].info
            for id in ids {
                var k=id
                while k>=0 && covered.insert(k).inserted {k=nodes[k].parent}
                if k>=0 {
                    nodes[k].logical=Self.addSize(nodes[k].logical,-max(0,f.size));nodes[k].allocated=Self.addSize(nodes[k].allocated,-max(0,f.disk))
                    while common>k {common=nodes[common].parent}
                }
            }
            if ids.count==f.links {nodes[common].possible=Self.addSize(nodes[common].possible,f.disk)}
        }
        for i in nodes.indices.reversed() where i>0 {
            let p=nodes[i].parent,a=nodes[i]
            if a.partial && a.info.error != EXDEV {nodes[p].partial=true}
            nodes[p].logical=Self.addSize(nodes[p].logical,a.logical)
            nodes[p].allocated=Self.addSize(nodes[p].allocated,a.allocated)
            nodes[p].possible=Self.addSize(nodes[p].possible,a.possible)
        }
    }
    /// A small copy for display while scanning: the upper levels plus the folders the user has open.
    func outline(depth:Int,open:String?)->Tree{
        var copy=Tree(root:root)
        copy.denied=denied;copy.errors=errors;copy.elapsed=elapsed;copy.deniedPaths=deniedPaths
        var follow=Set<Int>([0])
        if let open{
            var path=open
            while path.count>root.count{
                if let id=lookup(path){follow.formUnion(trail(id));break}
                path=(path as NSString).deletingLastPathComponent
            }
        }
        var queue=[(source:0,target:copy.add(nodes[0]),level:0)],k=0
        copy.nodes[0].first = -1;copy.nodes[0].next = -1
        while k<queue.count{
            let (source,target,level)=queue[k];k+=1
            guard nodes[source].first>=0 else{continue}
            guard level<depth || follow.contains(source) else{copy.nodes[target].deferred=true;copy.nodes[target].partial=true;continue}
            var i=nodes[source].first
            while i>=0{
                var item=nodes[i];let next=item.next
                item.parent=target;item.first = -1;item.next = -1
                let id=copy.add(item)
                if item.info.folder{queue.append((i,id,level+1))}
                i=next
            }
        }
        copy.folders=folders;copy.omitted=nodes.count-copy.nodes.count
        return copy
    }
    static func addSize(_ a:Int64,_ b:Int64)->Int64{
        let (value,overflow)=a.addingReportingOverflow(b)
        return overflow ? (b>0 ? .max : .min) : value
    }
    func normalized(_ ids:[Int])->[Int] {
        let selected=Set(ids)
        return selected.filter{ id in
            var k=nodes[id].parent
            while k>=0 {if selected.contains(k){return false}; k=nodes[k].parent}
            return true
        }.sorted()
    }
    func totals(_ ids:[Int])->Totals {
        var stack=normalized(ids),seen=[UInt64:Int](),t=Totals()
        while let i=stack.popLast() {
            let a=nodes[i],f=a.info
            if f.error != 0 || a.placeholder {t.missing=true}
            if f.folder {stack+=children(i);continue}
            if f.links>1 {
                seen[f.ino,default:0]+=1
                if seen[f.ino]==Int(f.links){t.upper=Self.addSize(t.upper,a.allocated)}
                if seen[f.ino] != 1 {continue}
            } else {t.upper=Self.addSize(t.upper,a.possible)}
            t.logical=Self.addSize(t.logical,a.logical);t.disk=Self.addSize(t.disk,a.allocated)
        }
        return t
    }
}
