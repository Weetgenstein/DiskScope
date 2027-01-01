import Foundation
/// The data volume has two names. /System/Volumes/Data/Users and /Users are one folder, joined by the system's firmlinks.
/// Change events, running apps and library references use the short name even when the long one was scanned.
enum DataVolume{
    static let mount="/System/Volumes/Data"
    /// Folders that exist under both names, from the list that macOS itself uses.
    private static let links:[String]={
        let text=(try? String(contentsOfFile:"/usr/share/firmlinks",encoding:.utf8)) ?? ""
        let found=text.split(separator:"\n").compactMap{$0.split(separator:"\t").first.map(String.init)}.filter{$0.hasPrefix("/")}
        return found.isEmpty ? ["/Applications","/Library","/Users","/Volumes","/opt","/private","/usr/local"]:found
    }()
    private static func linked(_ path:String)->Bool{links.contains{path==$0 || path.hasPrefix($0+"/")}}
    static func contains(_ path:String)->Bool{path==mount || path.hasPrefix(mount+"/")}
    /// The short name, for comparing two locations.
    static func short(_ path:String)->String{path.hasPrefix(mount+"/") ? String(path.dropFirst(mount.count)):path}
    /// The long name of a location that is known to be on the data volume.
    static func long(_ path:String)->String{contains(path) ? path:path=="/" ? mount:mount+path}
    /// The name that a scan of `root` uses for a location.
    static func name(_ path:String,in root:String)->String{
        if contains(root){return !contains(path) && linked(path) ? long(path):path}
        guard path.hasPrefix(mount+"/") else{return path}
        let other=short(path)
        return linked(other) ? other:path
    }
}
