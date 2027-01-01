#if DEBUG
import Foundation
/// Files are created only for UI tests in a fresh, private directory owned by this process.
final class UITestFolder {
    let url=FileManager.default.temporaryDirectory.appendingPathComponent("DiskScope-ui-\(getpid())-"+UUID().uuidString)
    /// A test runner can end the app without notice. Remove sample folders whose process is gone.
    static func sweep(){
        let fm=FileManager.default,base=fm.temporaryDirectory
        for name in (try? fm.contentsOfDirectory(atPath:base.path)) ?? [] where name.hasPrefix("DiskScope-ui-"){
            let parts=name.split(separator:"-")
            guard parts.count>3,let pid=Int32(parts[2]),pid != getpid(),kill(pid,0) != 0,errno==ESRCH else{continue}
            try? fm.removeItem(at:base.appendingPathComponent(name))
        }
    }
    init(wide:Bool=false,rich:Bool=ProcessInfo.processInfo.arguments.contains("--rich"))throws{
        let fm=FileManager.default;Self.sweep()
        try fm.createDirectory(at:url,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        try fm.createDirectory(at:url.appendingPathComponent("Shelf"),withIntermediateDirectories:false)
        try Data("Read me".utf8).write(to:url.appendingPathComponent("Shelf/Readme.txt"))
        try Data(repeating:55,count:100000).write(to:url.appendingPathComponent("Second.dat"))
        if rich{try fillRich()}
        if wide{
            for i in 0..<100000 {
                let fd=open(url.appendingPathComponent("File-\(i)").path,O_CREAT|O_EXCL|O_WRONLY,0o600)
                guard fd>=0 else{throw POSIXError(.EIO)}
                close(fd)
            }
        }
    }
    private func put(_ path:String,_ data:Data)throws{
        let to=url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at:to.deletingLastPathComponent(),withIntermediateDirectories:true);try data.write(to:to)
    }
    /// Synthetic apps, caches, copies and broken links for checking every analysis view.
    private func fillRich()throws{
        func plist(_ d:[String:Any])throws->Data{try PropertyListSerialization.data(fromPropertyList:d,format:.xml,options:0)}
        for (name,id,size) in [("Sample Editor","org.sample.editor",11_000_000),("Sample Player","org.sample.player",6_000_000)]{
            try put("Applications/\(name).app/Contents/Info.plist",plist(["CFBundleIdentifier":id,"CFBundleName":name,"CFBundleShortVersionString":"2.1","CFBundleExecutable":name]))
            try put("Applications/\(name).app/Contents/MacOS/\(name)",Data(repeating:1,count:size))
            try put("Applications/\(name).app/Contents/Frameworks/libcommon.dylib",Data(repeating:8,count:2_500_000))
            try put("Library/Caches/\(id)/Cache.bin",Data(repeating:UInt8(size%251),count:size/3))
            try put("Library/Application Support/\(id)/Default/history.sqlite",Data("SQLite format 3\0".utf8)+Data(count:size/2))
        }
        try put("Library/Caches/org.removed.viewer/old.bin",Data(repeating:4,count:3_000_000))
        try put("Library/Application Support/org.removed.viewer/Profiles/bookmarks.db",Data(count:800_000))
        try put("Library/LaunchAgents/org.removed.agent.plist",plist(["Label":"org.removed.agent","Program":url.path+"/Applications/Gone"]))
        for i in 0..<60{try put("Projects/Site/page-\(i).html",Data(repeating:UInt8(i),count:3000*(i+1)))}
        for n in ["A","B"]{try put("Projects/Photos \(n)/holiday.jpg",Data([0xff,0xd8,0xff])+Data(repeating:33,count:4_000_000))}
        let disk=url.appendingPathComponent("Library/Application Support/org.sample.editor/rootfs.img")
        var block=Data(count:1200);block.replaceSubrange(0x438..<0x43a,with:[0x53,0xef]);try block.write(to:disk)
        let handle=try FileHandle(forWritingTo:disk);try handle.truncate(atOffset:10_740_000_000);try handle.close()
        try FileManager.default.createSymbolicLink(atPath:url.path+"/Projects/latest",withDestinationPath:"missing")
    }
    deinit{try? FileManager.default.removeItem(at:url)}
}
#endif
