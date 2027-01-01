import Foundation
import CryptoKit
struct DuplicateGroup:Sendable,Identifiable{
    let members:[Int]
    let hardLinks:[Int:[Int]]
    let clones:Set<Int>
    let contexts:[Int:String]
    let digest:String?
    let bytes:Int64
    var id:Int{members.first ?? -1}
    var all:[Int]{members.flatMap{[$0]+(hardLinks[$0] ?? [])}}
    var isLinksOnly:Bool{members.count==1}
    var warning:String{
        if isLinksOnly{return L("Multiple paths to the same inode. Removing one link may release nothing.","多个路径指向同一 inode，移除一个链接可能无法释放空间。")}
        if !contexts.isEmpty{return L("Shared content in app or runtime locations. Each copy may be required independently.","应用或运行环境中存在相同内容，每份副本可能均为必需。")}
        if !clones.isEmpty{return L("APFS clone IDs match. Physical blocks may be shared.","APFS 克隆标识一致，物理块可能共享。")}
        return L("Matching bytes do not establish that a copy is unnecessary. Keep intentional copies.","内容相同不能证明副本多余，请保留有意制作的副本。")
    }
}
struct DuplicateResult:Sendable {
    var groups=[DuplicateGroup]()
    var changed=0, skippedCloud=0, verified=0
}
struct DuplicateAnalyzer:Sendable{
    var minimum:Int64=1
    var extensions=Set<String>()
    var control=Control()
    private func hash(_ f:LocalReader,sample:Bool)throws->Data {
        var sha=SHA256()
        let n=f.info.size
        if sample && n>12288 {
            for pos in [0,n/2-2048,n-4096] {sha.update(data:try f.read(at:pos,count:4096))}
        }else{
            var pos:Int64=0
            while pos<n{
                guard control.ready() else{throw ScanFailure.cancelled}
                let count=Int(min(1024*1024,n-pos))
                sha.update(data:try f.read(at:pos,count:count));pos+=Int64(count)
            }
        }
        // The shown checksum covers the data only, like other tools. A resource fork extends the key used for grouping.
        var key=Data(sha.finalize()),fork=SHA256()
        let size=try f.forkSize()
        if size>0{
            if sample && n>12288{withUnsafeBytes(of:size){fork.update(bufferPointer:$0)}}
            else{try forkBlocks(size){fork.update(data:try f.fork(at:$0,count:$1))}}
            key.append(contentsOf:fork.finalize())
        }
        try f.verify();return key
    }
    private func forkBlocks(_ size:Int,_ read:(Int,Int)throws->Void)throws{
        for at in stride(from:0,to:size,by:1024*1024){
            guard control.ready() else{throw ScanFailure.cancelled}
            try read(at,min(1024*1024,size-at))
        }
    }
    private func compare(_ lhs:LocalReader,_ rhs:LocalReader)throws->Bool{
        guard lhs.info.size==rhs.info.size else{return false}
        var index:Int64=0
        while index<lhs.info.size{
            guard control.ready() else{throw ScanFailure.cancelled}
            let n=Int(min(1024*1024,lhs.info.size-index))
            guard try lhs.read(at:index,count:n)==rhs.read(at:index,count:n) else{return false}
            index+=Int64(n)
        }
        let size=try lhs.forkSize()
        guard try rhs.forkSize()==size else{return false}
        var same=true
        try forkBlocks(size){if same,try lhs.fork(at:$0,count:$1) != rhs.fork(at:$0,count:$1){same=false}}
        try lhs.verify();try rhs.verify();return same
    }
    static func risk(_ path:String)->String?{
        let terms=[".app/","/frameworks/","/office","microsoft","ibkr","ib gateway","trader workstation","/jre/","/jbr/","/jdk","/python","anaconda","miniconda","/envs/","/node_modules/","/developer/","/lib/","/cellar/"]
        let lower=path.lowercased()
        guard let match=terms.first(where:{lower.contains($0)}) else{return nil}
        if let app=path.split(separator:"/").last(where:{$0.hasSuffix(".app")}){return String(app)}
        return match
    }
    func find(_ t:Tree,under:Int=0,progress:(Int)->Void={_ in})throws->DuplicateResult{
        var result=DuplicateResult(),sizes=[Int64:[Int]]()
        var stack=[under]
        while let i=stack.popLast() {
            let a=t.nodes[i]
            guard control.ready() else{throw ScanFailure.cancelled}
            if a.placeholder {result.skippedCloud+=1;continue}
            if a.info.folder {stack+=t.children(i);continue}
            guard a.info.regular,a.info.error==0,a.logical>=minimum,extensions.isEmpty || extensions.contains(a.ext) else{continue}
            sizes[a.logical,default:[]].append(i)
        }
        for (size,ids) in sizes where ids.count>1{
            var unique=[UInt64:Int](),aliases=[Int:[Int]]()
            for i in ids{
                let inode=t.nodes[i].info.ino
                if let first=unique[inode]{aliases[first,default:[]].append(i)}
                else{unique[inode]=i}
            }
            var linkedAlready=Set<Int>()
            func group(_ items:[Int],digest:Data?)->DuplicateGroup{
                var cloneIDs=[UInt64:[Int]](),contexts=[Int:String](),links=[Int:[Int]]()
                for i in items {
                    let path=t.path(i)
                    let clone=ds_clone(path)
                    if clone != 0{cloneIDs[clone,default:[]].append(i)}
                    if let risk=Self.risk(path){contexts[i]=risk}
                    if let other=aliases[i]{
                        links[i]=other.filter{t.nodes[$0].info.same(ds_info(t.path($0)))}
                        linkedAlready.insert(i)
                    }
                }
                return DuplicateGroup(members:items,hardLinks:links,clones:Set(cloneIDs.values.filter{$0.count>1}.flatMap{$0}),contexts:contexts,digest:digest?.prefix(32).map{String(format:"%02x",$0)}.joined(),bytes:size)
            }
            if unique.count>1{
                var samples=[Data:[Int]]()
                for i in unique.values{
                    guard control.ready() else{throw ScanFailure.cancelled}
                    do{let value=try hash(LocalReader(t,i),sample:true);samples[value,default:[]].append(i)}
                    catch is ScanFailure{throw ScanFailure.cancelled}
                    catch{result.changed+=1}
                    result.verified+=1
                    if result.verified%64==0{progress(result.verified)}
                }
                for (sample,candidates) in samples where candidates.count>1{
                    var digests=[Data:[Int]]()
                    for i in candidates{
                        do {
                            let key=size<=12288 ? sample : try hash(LocalReader(t,i),sample:false)
                            digests[key,default:[]].append(i)
                        }catch is ScanFailure{throw ScanFailure.cancelled}
                        catch{result.changed+=1}
                    }
                    for (key,matches) in digests where matches.count>1 {
                        guard let first=matches.first,let reference=try? LocalReader(t,first) else{result.changed+=1;continue}
                        var confirmed=[first]
                        for i in matches.dropFirst(){
                            do{if try compare(reference,LocalReader(t,i)){confirmed.append(i)}}
                            catch is ScanFailure{throw ScanFailure.cancelled}
                            catch{result.changed+=1}
                        }
                        confirmed=confirmed.filter{t.nodes[$0].info.same(ds_info(t.path($0)))}
                        if confirmed.count>1{result.groups.append(group(confirmed,digest:key))}
                    }
                }
            }
            for i in aliases.keys where !linkedAlready.contains(i) && t.nodes[i].info.same(ds_info(t.path(i))){
                let g=group([i],digest:nil)
                if g.all.count>1 {result.groups.append(g)}
            }
        }
        result.groups.sort{$0.bytes==$1.bytes ? $0.id<$1.id:$0.bytes>$1.bytes}
        return result
    }
}
