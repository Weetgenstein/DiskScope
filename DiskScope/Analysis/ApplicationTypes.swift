import Foundation
import Security

enum Confidence:Int,Sendable,Comparable {
    case unknown,possible,probable,confirmed
    static func <(lhs:Self,rhs:Self)->Bool{lhs.rawValue<rhs.rawValue}
    var title:String{
        switch self{
        case .unknown:L("Unknown","未知")
        case .possible:L("Possible","可能")
        case .probable:L("Probable","很可能")
        case .confirmed:L("Confirmed","已确认")
        }
    }
}
enum StorageRole:String,Sendable,CaseIterable {
    case bundle,support,user,cache,preferences,logs,runtime,shared,resources,virtualMachine,plugin,update,launch
    var title:String{
        switch self {
        case .bundle:L("Application bundle","应用本体")
        case .support:L("Application support","应用支持数据")
        case .user:L("User data","用户数据")
        case .cache:L("Cache","缓存")
        case .preferences:L("Preferences","偏好设置")
        case .logs:L("Logs","日志")
        case .runtime:L("Runtime","运行环境")
        case .shared:L("Shared components","共享组件")
        case .resources:L("Downloaded resources","下载资源")
        case .virtualMachine:L("Virtual machine","虚拟机")
        case .plugin:L("Plug-ins and extensions","插件和扩展")
        case .update:L("Update package","更新包")
        case .launch:L("Launch item","启动项")
        }
    }
    static func classify(_ a:Item,default fallback:Self)->Self{
        let s=a.name.lowercased()
        // Such as Cache.db, which macOS creates for many apps.
        if ["sqlite","db","sqlite3"].contains(a.ext) && s.contains("cache"){return .cache}
        if ["qcow2","vmdk","vdi","pvm","vhdx","vhd","sparsebundle"].contains(a.ext) || ["rootfs.img","docker.raw","disk.img","virtual machines","vm","vms"].contains(s){return .virtualMachine}
        if ["cache","caches","gpucache","code cache","httpstorages","cachestorage","webcache"].contains(s){return .cache}
        if ["preferences","settings"].contains(s) || a.ext=="plist" {return .preferences}
        if ["logs","crashreports","log"].contains(s) || a.ext=="log"{return .logs}
        if ["plugins","plug-ins","extensions"].contains(s) || ["plugin","appex","bundle"].contains(a.ext){return .plugin}
        if ["jre","jdk","envs","runtime","runtimes","lib","node_modules","python","jbr"].contains(s) || ["dylib","so","jar","framework"].contains(a.ext){return .runtime}
        if ["updates","updater","update","packages","pending"].contains(s) || ["pkg","dmg"].contains(a.ext){return .update}
        if ["resources","steamapps","downloads","content","assets"].contains(s){return .resources}
        if ["userdata","user data","default","profiles","saves","documents","chat","bookmarks","history","wallet","local storage","indexeddb","databases"].contains(s) || ["sqlite","db","sqlite3","keychain-db"].contains(a.ext){return .user}
        return fallback
    }
}
extension Tree{
    /// Looks for personal data at any depth of a cache. Names that caches also use for plain subfolders,
    /// such as Default, Profiles or Databases, are not enough by themselves. What they hold decides.
    func holdsPersonalData(_ folder:Int)->Bool{
        var stack=children(folder)
        while let i=stack.popLast(){
            let n=nodes[i]
            if StorageRole.classify(n,default:.cache) == .user && !["default","profiles","documents","databases"].contains(n.name.lowercased()){return true}
            if n.info.folder{stack+=children(i)}
        }
        return false
    }
}
struct Association:Identifiable,Sendable{
    let id:Int
    var role:StorageRole
    var confidence:Confidence
    var evidence:[String]
    var shared=false
}
struct AppRecord:Identifiable,Sendable{
    var id:Int
    var name:String
    var bundleID:String
    var version:String
    var developer:String
    var team:String
    var appGroups:Set<String>
    var roots=[Association]()
    var breakdown=[StorageRole:Int64]()
    var total:Int64=0,cleanable:Int64=0
    var incomplete=false
    /// Path of an installed app outside the scanned folder. Its own size is then unknown.
    var outside:String?
}
struct AppAnalysis:Sendable {
    var apps=[AppRecord]()
    var owners=[Int:[Int]]()
    var global:Int64=0
    var shared=Set<Int>()
    func matches(_ t:Tree,_ i:Int)->[(AppRecord,Association)]{
        for ancestor in t.trail(i).reversed(){
            if let indices=owners[ancestor] {
                return indices.compactMap{index in
                    let app=apps[index]
                    guard let item=app.roots.first(where:{$0.id==ancestor}) else{return nil}
                    return (app,item)
                }
            }
        }
        return []
    }
}
struct SigningInfo:Sendable {
    var team="",identifier="",developer=""
    var groups=Set<String>()
    static func read(_ path:String)->Self {
        var code:SecStaticCode?,info:CFDictionary?
        var result=Self()
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath:path) as CFURL,SecCSFlags(),&code)==errSecSuccess,
              let code,SecCodeCopySigningInformation(code,SecCSFlags(rawValue:kSecCSSigningInformation),&info)==errSecSuccess,
              let contents=info as? [String:Any] else{return result}
        result.team=contents[kSecCodeInfoTeamIdentifier as String] as? String ?? ""
        result.identifier=contents[kSecCodeInfoIdentifier as String] as? String ?? ""
        if let certs=contents[kSecCodeInfoCertificates as String] as? [SecCertificate],let cert=certs.first{
            result.developer=(SecCertificateCopySubjectSummary(cert) as String?) ?? ""
        }
        let ent=contents[kSecCodeInfoEntitlementsDict as String] as? [String:Any]
        result.groups=Set(ent?["com.apple.security.application-groups"] as? [String] ?? [])
        return result
    }
}
