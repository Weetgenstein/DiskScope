import Foundation

/// A scan session is created only by choosing or dropping a folder. The cache cannot start a session.
struct ScanAccess:Sendable {
    private(set) var root:String?
    private(set) var denied=Set<String>()
    mutating func begin(_ path:String){root=path;denied.removeAll()}
    mutating func end(){root=nil;denied.removeAll()}
    mutating func record(_ path:String,_ failures:Set<String>){
        guard root != nil else{return}
        root=path;denied.formUnion(failures)
    }
    /// The user opened a refused folder again. Access may have been allowed in the meantime.
    mutating func retry(_ path:String){denied=denied.filter{$0 != path && !$0.hasPrefix(path+"/")}}
    func accepts(_ path:String)->Bool{
        guard let root,path==root || path.hasPrefix(root=="/" ? "/" : root+"/") else{return false}
        var current=path
        while true{
            if denied.contains(current){return false}
            if current==root || current=="/" || current.isEmpty{return true}
            current=(current as NSString).deletingLastPathComponent
        }
    }
}
struct IndexSummary:Sendable {
    let path:String
    let count:Int
    var name:String{path=="/" ? "Macintosh HD":(path as NSString).lastPathComponent}
}
extension ScanFailure:LocalizedError{
    var errorDescription:String?{
        switch self{
        case .invalidRoot(let code):
            if code==EPERM || code==EACCES {return L("Permission Denied","权限不足")}
            if code==ESTALE || code==ENOENT{return L("The disk or folder is no longer available at this location. Results show the last scan. Scan again when it is back.","此位置的磁盘或文件夹已不可用。当前显示上次扫描结果，恢复后请重新扫描。")}
            if code==0{return L("Choose a local, readable directory.","请选择可读取的文件夹。")}
            return String(cString:strerror(code))
        case .cancelled:return L("Cancelled","已取消")
        }
    }
}
enum Verification {
    case none,cached,scanning,verified,incomplete,denied
    var title:String{
        switch self{
        case .none:L("Ready","就绪")
        case .cached:L("Cached","缓存结果")
        case .scanning:L("Scanning","正在扫描")
        case .verified:L("Verified","已验证")
        case .incomplete:L("Incomplete","结果不完整")
        case .denied:L("Permission Denied","权限不足")
        }
    }
    /// A refused root has no usable result. Restricted folders below it only make the result incomplete.
    static func outcome(_ t:Tree)->Verification{
        guard let root=t.nodes.first else{return .incomplete}
        return root.info.denied ? .denied:root.partial ? .incomplete:.verified
    }
}
