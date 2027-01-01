import Foundation

enum Language: String, CaseIterable, Identifiable, Sendable {
    case system,english="en",chinese="zh-Hans"
    var id: String {rawValue}
    var title:String{
        switch self {
        case .system: return L("System language","跟随系统")
        case .english:return "English"
        case .chinese:return "简体中文"
        }
    }
    static var current:Language {Language(rawValue:UserDefaults.standard.string(forKey:"interfaceLanguage") ?? "") ?? .system}
}

// The catalog is generated from these literal pairs. Command-line tests use the same fallback.
func L(_ english:String,_ chinese:String)->String {
    let lang=Language.current
    if lang == .system {
        let fallback=Locale.preferredLanguages.first?.hasPrefix("zh-Hans")==true ? chinese : english
        return Bundle.main.localizedString(forKey:english,value:fallback,table:nil)
    }
    let fallback=lang == .chinese ? chinese:english
    guard let path=Bundle.main.path(forResource:lang.rawValue,ofType:"lproj"),let bundle=Bundle(path:path) else{return fallback}
    return bundle.localizedString(forKey:english,value:fallback,table:nil)
}
enum Metric:Int,CaseIterable,Identifiable,Sendable {
    case allocated,logical,reclaimable
    var id:Int {rawValue}
    var title:String {
        switch self{
        case .allocated: L("Allocated","分配容量")
        case .logical: L("Logical","逻辑容量")
        case .reclaimable: L("Reclaimable · upper estimate","预计可释放上限")
        }
    }
    func value(_ item:Item)->Int64 {
        switch self {case .allocated: item.allocated;case .logical:item.logical;case .reclaimable:item.possible}
    }
}
struct ByteUnits:Hashable,Sendable {
    var binary=false
    private var scale:Int64 {binary ? 1024:1000}
    func string(_ bytes:Int64,precise:Bool=false)->String {
        if bytes<0{return "—"}
        if bytes<scale{return "\(bytes) B"}
        let units=binary ? ["B","KiB","MiB","GiB","TiB","PiB","EiB"] : ["B","KB","MB","GB","TB","PB","EB"]
        var v=Double(bytes),i=0
        while i<units.count-1 && v>=Double(scale) {v/=Double(scale);i+=1}
        let digits=precise || v<10 ? 2 : v<100 ? 1:0
        return String(format:"%.*f %@",digits,v,units[i])
    }
    func interval(_ amount:Int64,missing:Bool=false)->String{
        if missing {return L("Unknown","未知")}
        return amount>0 ? "0 – "+string(amount,precise:true):"0 B"
    }
}
enum Order:Int,CaseIterable,Identifiable,Sendable {
    case largest,smallest,name,modified
    var id:Int{rawValue}
    var title:String{
        switch self {
        case .largest:L("Largest first","容量从大到小")
        case .smallest:L("Smallest first","容量从小到大")
        case .name:L("Name","名称")
        case .modified:L("Recently modified","最近修改")
        }
    }
}
struct Listing:Equatable,Sendable {
    var metric=Metric.allocated
    var order=Order.largest
    var hidden=false
    func sort(_ ids:[Int],_ t:Tree)->[Int] {
        ids.sorted {i,j in
            let a=t.nodes[i],b=t.nodes[j]
            if a.pending != b.pending {return !a.pending}
            if order == .modified && a.info.modified != b.info.modified {return a.info.modified>b.info.modified}
            if order == .largest || order == .smallest {
                let x=metric.value(a),y=metric.value(b)
                if x != y {return order == .largest ? x>y:x<y}
            }
            return a.name < b.name
        }
    }
    func children(_ id:Int,_ t:Tree)->[Int] {
        sort(t.children(id).filter{hidden || !t.nodes[$0].hidden},t)
    }
}
extension Tree {
    func trail(_ id:Int)->[Int] {
        guard nodes.indices.contains(id) else{return []}
        var result=[Int](),k=id
        while k>=0 {result.append(k);k=nodes[k].parent}
        return result.reversed()
    }
    func descendants(_ parent:Int,includeRoot:Bool=true)->[Int] {
        var result=includeRoot ? [parent]:[],stack=children(parent)
        while let i=stack.popLast(){
            result.append(i)
            if nodes[i].first>=0 {stack+=children(i)}
        }
        return result
    }
    static func withoutPermission(_ n:Int)->String{n.formatted()+" "+L("without permission","处无权限")}
    /// Counts of locations that could not be read, by cause.
    var errorSummary:String?{
        var parts=[String]()
        if denied>0{parts.append(Self.withoutPermission(denied))}
        if errors>denied{parts.append((errors-denied).formatted()+" "+L("could not be read","处读取失败"))}
        return parts.isEmpty ? nil:parts.joined(separator:" · ")
    }
    /// Refused locations inside one folder. Unknown for a result loaded from the index, which keeps no list of them.
    func deniedCount(in id:Int)->Int{
        guard item(id)?.partial==true else{return 0}
        let base=path(id),prefix=base=="/" ? "/":base+"/"
        return deniedPaths.reduce(0){$0+($1.hasPrefix(prefix) ? 1:0)}
    }
    func below(_ id:Int,_ folder:Int)->Bool {
        var k=id
        while k>folder {k=nodes[k].parent}
        return k==folder
    }
    func totalsForDisplay(_ ids:[Int])->Totals {
        if ids.count==1,let i=ids.first{
            let a=nodes[i]
            return Totals(logical:a.logical,disk:a.allocated,upper:a.possible,missing:a.partial || a.placeholder)
        }
        return totals(ids)
    }
}
extension Item {
    var status:String? {
        if info.denied{return L("Permission Denied","权限不足")}
        if info.error==EXDEV || excluded{return L("Excluded from this scan","本次未扫描")}
        if info.error != 0{return String(cString:strerror(info.error))}
        if placeholder{return L("Cloud placeholder","云端占位文件")}
        if pending || deferred{return L("Scanning","正在扫描")}
        if partial{return L("Incomplete","结果不完整")}
        if info.link{return L("Symbolic link","符号链接")}
        if info.regular && info.links>1{return L("Hard links","硬链接")+" ×\(info.links)"}
        if info.flags & 0x20 != 0{return L("Compressed","已压缩")}
        return nil
    }
    var modifiedDate:Date {Date(timeIntervalSince1970:Double(info.modified)/1e9)}
    var ext:String {(name as NSString).pathExtension.lowercased()}
}
