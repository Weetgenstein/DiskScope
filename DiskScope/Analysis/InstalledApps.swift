import Foundation
/// Applications known to this Mac, including those outside the scanned folder.
/// Without them, scanning only a home folder would make every installed app look removed.
struct InstalledApps:Sendable{
    struct Entry:Sendable{
        var path:String,name:String,bundleID:String,version="—",developer="",team=""
        var groups=Set<String>()
    }
    var entries=[Entry]()
    /// Asks Launch Services, which also knows apps on external disks and in custom folders.
    var registered:@Sendable (String)->Bool={_ in false}
    static func read(_ path:String)->Entry?{
        guard let info=LocalReader.plist(path+"/Contents/Info.plist") ?? LocalReader.plist(path+"/Info.plist"),
            let id=info["CFBundleIdentifier"] as? String,!id.isEmpty else{return nil}
        let name=info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let signed=SigningInfo.read(path)
        return Entry(path:path,name:name,bundleID:id,version:info["CFBundleShortVersionString"] as? String ?? info["CFBundleVersion"] as? String ?? "—",developer:signed.developer,team:signed.team,groups:signed.groups)
    }
    static func discover(in folders:[String]=["/Applications","/System/Applications",FileManager.default.homeDirectoryForCurrentUser.path+"/Applications"],control:Control=Control())throws->[Entry]{
        var result=[Entry](),queue=folders.map{($0,0)}
        while let (folder,depth)=queue.popLast(){
            guard control.ready() else{throw ScanFailure.cancelled}
            for name in (try? FileManager.default.contentsOfDirectory(atPath:folder)) ?? [] where !name.hasPrefix("."){
                let path=folder+"/"+name
                if name.hasSuffix(".app"){if let app=read(path){result.append(app)}}
                else if depth<2 && ds_info(path).folder{queue.append((path,depth+1))}
            }
        }
        return result
    }
    enum Match:Equatable{case system,installed(String),sameVendor(String),none}
    /// Library folders use bundle IDs, IDs of helpers and extensions, or group IDs with a team prefix.
    func match(_ raw:String)->Match{
        var id=raw.lowercased(),team=""
        if let dot=raw.firstIndex(of:"."),raw.distance(from:raw.startIndex,to:dot)==10,raw[..<dot].allSatisfy({$0.isASCII && ($0.isUppercase || $0.isNumber)}){
            team=String(raw[..<dot]);id=String(raw[raw.index(after:dot)...]).lowercased()
        }
        for prefix in ["systemgroup.","group."] where id.hasPrefix(prefix){id.removeFirst(prefix.count)}
        if id=="com.apple" || id.hasPrefix("com.apple.") || id.hasPrefix("apple."){return .system}
        if !team.isEmpty,let app=entries.first(where:{$0.team==team}){return .installed(app.name)}
        var vendor:String?
        let words=id.split(separator:".").prefix(2)
        for app in entries{
            let other=app.bundleID.lowercased()
            if id==other || id.hasPrefix(other+".") || app.groups.contains(where:{$0.caseInsensitiveCompare(raw) == .orderedSame}){return .installed(app.name)}
            if words.count==2 && other.split(separator:".").prefix(2)==words{vendor=vendor ?? app.name}
        }
        if registered(raw) || registered(id){return .installed(raw)}
        // An extension or helper carries its app's ID plus one more word.
        let parent=id.split(separator:".").dropLast()
        if parent.count>=3,registered(parent.joined(separator:".")){return .installed(raw)}
        return vendor.map(Match.sameVendor) ?? .none
    }
    func named(_ name:String)->Bool{entries.contains{$0.name.caseInsensitiveCompare(name) == .orderedSame || (($0.path as NSString).lastPathComponent as NSString).deletingPathExtension.caseInsensitiveCompare(name) == .orderedSame}}
}
