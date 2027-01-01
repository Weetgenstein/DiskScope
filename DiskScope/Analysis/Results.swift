import Foundation
/// Analysis results for display. They refer to files by path, because tree numbers change with every scan.
struct PieceRow:Identifiable,Sendable,Equatable{
    var path:String
    var role:StorageRole
    var confidence:Confidence
    var evidence:[String]
    var shared:Bool
    var bytes:Int64
    var id:String{path}
}
struct AppRow:Identifiable,Sendable,Equatable{
    var location:String
    var name:String,bundleID:String,version:String,developer:String,team:String
    var outside:Bool
    var breakdown:[StorageRole:Int64]
    var total:Int64,cleanable:Int64
    var incomplete:Bool
    var pieces:[PieceRow]
    var id:String{location}
    func bytes(_ roles:StorageRole...)->Int64{roles.reduce(0){Tree.addSize($0,breakdown[$1] ?? 0)}}
    var support:Int64{bytes(.support,.resources,.logs,.preferences,.plugin,.launch)}
    var runtime:Int64{bytes(.runtime,.virtualMachine,.update)}
}
struct AppResults:Sendable{
    var apps=[AppRow]()
    var total:Int64=0
    var ownership=[String:[FileExplainer.Owner]]()
    init(){}
    init(_ t:Tree,_ a:AppAnalysis){
        total=a.global
        for app in a.apps{
            let pieces=app.roots.map{r in PieceRow(path:t.path(r.id),role:r.role,confidence:r.confidence,evidence:r.evidence,shared:r.shared,bytes:t.nodes[r.id].allocated)}
            apps.append(AppRow(location:app.outside ?? t.path(app.id),name:app.name,bundleID:app.bundleID,version:app.version,developer:app.developer,team:app.team,outside:app.outside != nil,breakdown:app.breakdown,total:app.total,cleanable:app.cleanable,incomplete:app.incomplete,pieces:pieces))
            for p in pieces{ownership[p.path,default:[]].append(.init(name:app.name,bundleID:app.bundleID,confidence:p.confidence,evidence:p.evidence,shared:p.shared))}
        }
    }
    /// Owners of the closest matching folder above or at the path.
    func owners(_ path:String)->[FileExplainer.Owner]{
        var p=path
        while p.count>1{
            if let found=ownership[p]{return found.sorted{$0.confidence>$1.confidence}}
            p=(p as NSString).deletingLastPathComponent
        }
        return []
    }
}
struct LeftoverRow:Identifiable,Sendable,Equatable{
    var path:String,reason:String,owner:String
    var evidence:[String]
    var confidence:Confidence
    var impact:String,advice:String
    var regenerable:Bool
    var bytes:Int64
    var modified:Date
    var id:String{path}
    var name:String{(path as NSString).lastPathComponent}
    init(_ t:Tree,_ o:Orphan){
        let n=t.nodes[o.id]
        path=t.path(o.id);reason=o.reason;owner=o.owner;evidence=o.evidence;confidence=o.confidence
        impact=o.impact;advice=o.advice;regenerable=o.regenerable;bytes=n.allocated;modified=n.modifiedDate
    }
}
struct DuplicateRow:Identifiable,Sendable,Equatable{
    enum Relation:Sendable{
        case copy,clone,hardLink
        var title:String{
            switch self{
            case .copy:L("Separate copy","独立副本")
            case .clone:L("APFS clone","APFS 克隆")
            case .hardLink:L("Hard link, same file","硬链接，同一文件")
            }
        }
    }
    struct Member:Identifiable,Sendable,Equatable{var path:String,relation:Relation,context:String?;var id:String{path}}
    var members:[Member]
    var bytes:Int64
    var digest:String?
    var warning:String
    var caution:Bool
    var id:String{members.first?.path ?? ""}
    var name:String{(id as NSString).lastPathComponent}
    /// Distinct files. Hard links to the same file do not count twice.
    var copies:Int{members.filter{$0.relation != .hardLink}.count}
    init(_ t:Tree,_ g:DuplicateGroup){
        members=g.members.flatMap{i in
            [Member(path:t.path(i),relation:g.clones.contains(i) ? .clone:.copy,context:g.contexts[i])]+(g.hardLinks[i] ?? []).map{Member(path:t.path($0),relation:.hardLink,context:g.contexts[i])}
        }
        bytes=g.bytes;digest=g.digest;warning=g.warning;caution=g.isLinksOnly || !g.contexts.isEmpty
    }
}
struct DuplicateResults:Sendable{
    var rows=[DuplicateRow]()
    var changed=0,skippedCloud=0,verified=0
    var folder=""
    init(_ t:Tree,_ r:DuplicateResult,folder:String){rows=r.groups.map{DuplicateRow(t,$0)};changed=r.changed;skippedCloud=r.skippedCloud;verified=r.verified;self.folder=folder}
    init(){}
}
/// Warnings shown before moving items to the Trash, derived from analyses that were already run.
enum RemovalNotes{
    static func collect(_ t:Tree,_ ids:[Int],apps:AppResults?,duplicates:DuplicateResults?,graph:DependencyGraph?)->(notes:[Int:[String]],shared:Set<Int>){
        var notes=[Int:[String]](),shared=Set<Int>()
        let paths=ids.map{($0,t.path($0))}
        func covering(_ p:String)->Int?{paths.first{p==$0.1 || p.hasPrefix($0.1+"/")}?.0}
        for (path,owners) in apps?.ownership ?? [:] where owners.contains(where:\.shared){
            if let id=covering(path){
                shared.insert(t.lookup(path) ?? id)
                notes[id,default:[]].append(L("Shared by","共用方")+" · "+Set(owners.map(\.name)).sorted().joined(separator:", "))
            }
        }
        for row in duplicates?.rows ?? []{
            let chosen=row.members.compactMap{covering($0.path)}
            if let id=chosen.first,chosen.count==row.members.count{
                notes[id,default:[]].append(L("Every copy of this content is selected. None would remain.","已选中此内容的全部副本，不会保留任何一份。")+" · "+row.name)
            }
        }
        for (path,users) in graph?.incoming ?? [:]{
            guard let id=covering(path) else{continue}
            let outside=Set(users.map(\.source).filter{covering($0)==nil}).sorted()
            if let first=outside.first{
                shared.insert(t.lookup(path) ?? id)
                notes[id,default:[]].append(L("Used by","使用者")+" · "+first+(outside.count>1 ? " +\(outside.count-1)":""))
            }
        }
        // Long lists hide the important lines.
        return (notes.mapValues{let s=$0.sorted();return s.count>6 ? Array(s.prefix(6))+["… +\(s.count-6)"]:s},shared)
    }
}
