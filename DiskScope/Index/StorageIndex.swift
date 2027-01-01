import Foundation
import SQLite3
enum IndexFailure:Error {case database, invalid}
/// One row per folder, holding the records of its direct children. A change rewrites only the folders involved.
final class StorageIndex {
    private var db:OpaquePointer?
    private static let schema="CREATE TABLE IF NOT EXISTS state(root TEXT,volume TEXT,n INTEGER,version TEXT);CREATE TABLE IF NOT EXISTS folders(ino INTEGER PRIMARY KEY,data BLOB)"
    init(_ file:String)throws {
        guard sqlite3_open_v2(file,&db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE|SQLITE_OPEN_NOFOLLOW,nil)==SQLITE_OK else{throw IndexFailure.database}
        sqlite3_busy_timeout(db,1500)
        // The system default keeps 20,000 changed pages (80 MB) in memory during a transaction.
        try exec("PRAGMA trusted_schema=OFF; PRAGMA secure_delete=ON; PRAGMA cache_spill=1000; "+Self.schema)
    }
    deinit{sqlite3_close(db)}
    private func exec(_ sql:String)throws{guard sqlite3_exec(db,sql,nil,nil,nil)==SQLITE_OK else{throw IndexFailure.database}}
    private func statement(_ sql:String)throws->OpaquePointer{
        var q:OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&q,nil)==SQLITE_OK,let q else{throw IndexFailure.database};return q
    }
    private func volume(_ path:String)->String{
        (try? URL(fileURLWithPath:path).resourceValues(forKeys:[.volumeUUIDStringKey]).volumeUUIDString) ?? String(ds_info(path).dev)
    }
    private func bind(_ q:OpaquePointer,_ k:Int32,_ value:String){
        sqlite3_bind_text(q,k,value,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))
    }
    // Record: name length, flag for folders skipped on purpose, metadata, name bytes.
    private static func append(_ item:Item,to data:inout [UInt8]){
        var info=item.info,name=item.name
        // Folder totals are derived. Leaving them out keeps unchanged folders identical.
        if info.folder{info.size=0;info.disk=0}
        name.withUTF8{bytes in
            data.append(UInt8(bytes.count & 255));data.append(UInt8(bytes.count>>8));data.append(item.excluded ? 1:0)
            withUnsafeBytes(of:&info){data.append(contentsOf:$0)}
            data.append(contentsOf:bytes)
        }
    }
    private func current()->String?{
        guard let q=try? statement("SELECT version FROM state") else{return nil};defer{sqlite3_finalize(q)}
        guard sqlite3_step(q)==SQLITE_ROW,let text=sqlite3_column_text(q,0) else{return nil};return String(cString:text)
    }
    /// Returns the number of folder rows written.
    @discardableResult func save(_ t:Tree,control:Control=Control())throws->Int{
        try exec("BEGIN IMMEDIATE")
        var written=0
        do{
            let partial=t.origin != nil && current()==t.origin?.uuidString
            try exec("DELETE FROM state")
            if !partial{try exec("DROP TABLE folders;"+Self.schema)}
            let m=try statement("INSERT INTO state VALUES (?,?,?,?)");defer{sqlite3_finalize(m)}
            bind(m,1,t.root);bind(m,2,volume(t.root));sqlite3_bind_int64(m,3,Int64(t.nodes.count));bind(m,4,t.version.uuidString)
            guard sqlite3_step(m)==SQLITE_DONE else{throw IndexFailure.database}
            if partial{
                let live=Set(t.nodes.lazy.filter{$0.first>=0 && $0.parent>=0}.map{$0.info.ino}).union([0])
                let q=try statement("SELECT ino FROM folders");defer{sqlite3_finalize(q)}
                var gone=[Int64]()
                while sqlite3_step(q)==SQLITE_ROW{let k=sqlite3_column_int64(q,0);if !live.contains(UInt64(bitPattern:k)){gone.append(k)}}
                let d=try statement("DELETE FROM folders WHERE ino=?");defer{sqlite3_finalize(d)}
                for k in gone{sqlite3_reset(d);sqlite3_bind_int64(d,1,k);guard sqlite3_step(d)==SQLITE_DONE else{throw IndexFailure.database}}
            }
            let q=try statement("INSERT OR REPLACE INTO folders VALUES (?,?)");defer{sqlite3_finalize(q)}
            var data=[UInt8]()
            for id in t.nodes.indices where id==0 || t.nodes[id].first>=0{
                if written%64==0 && !control.ready(){throw ScanFailure.cancelled}
                let ino=t.nodes[id].info.ino
                if partial && !t.touched.contains(ino){continue}
                data.removeAll(keepingCapacity:true)
                if id==0{Self.append(t.nodes[0],to:&data)}
                var child=t.nodes[id].first
                while child>=0{Self.append(t.nodes[child],to:&data);child=t.nodes[child].next}
                sqlite3_reset(q);sqlite3_bind_int64(q,1,id==0 ? 0:Int64(bitPattern:ino))
                let ok=data.withUnsafeBytes{sqlite3_bind_blob64(q,2,$0.baseAddress,UInt64($0.count),nil)==SQLITE_OK && sqlite3_step(q)==SQLITE_DONE}
                guard ok else{throw IndexFailure.database}
                written+=1
            }
            try exec("COMMIT");return written
        }catch{try? exec("ROLLBACK");throw error}
    }
    /// Without `checkRoot` nothing outside the index file is read, so the result must be shown as cached.
    func load(_ path:String?=nil,checkRoot:Bool=true)throws->Tree?{
        let m=try statement("SELECT root,volume,n,version FROM state");defer{sqlite3_finalize(m)}
        guard sqlite3_step(m)==SQLITE_ROW,let p=sqlite3_column_text(m,0),let v=sqlite3_column_text(m,1),let w=sqlite3_column_text(m,3) else{return nil}
        let root=String(cString:p),count=Int(sqlite3_column_int64(m,2))
        guard root.hasPrefix("/"),path==nil || path==root,lexicalPath(root)==root,!checkRoot || volume(root)==String(cString:v),(1..<Int(Int32.max)).contains(count) else{return nil}
        var t=Tree(root:root),seen=Set<UInt64>(),queue=[Int](),k=0
        t.nodes.reserveCapacity(min(count,5_000_000))
        if let id=UUID(uuidString:String(cString:w)){t.version=id}
        let q=try statement("SELECT data FROM folders WHERE ino=?");defer{sqlite3_finalize(q)}
        func read(_ parent:Int,_ key:Int64)throws{
            sqlite3_reset(q);sqlite3_bind_int64(q,1,key)
            let status=sqlite3_step(q)
            if status==SQLITE_DONE && parent>=0{return} // An empty folder has no row.
            guard status==SQLITE_ROW,let base=sqlite3_column_blob(q,0) else{throw IndexFailure.invalid}
            let data=UnsafeRawBufferPointer(start:base,count:Int(sqlite3_column_bytes(q,0)))
            let fixed=3+MemoryLayout<DSInfo>.size
            var at=0,owner=parent
            while at<data.count{
                guard at+fixed<=data.count,t.nodes.count<count else{throw IndexFailure.invalid}
                let length=Int(data[at])|Int(data[at+1])<<8,info=data.loadUnaligned(fromByteOffset:at+3,as:DSInfo.self)
                guard at+fixed+length<=data.count,let name=String(bytes:UnsafeRawBufferPointer(rebasing:data[(at+fixed)..<(at+fixed+length)]),encoding:.utf8),
                    info.disk>=0,info.size>=0,owner<0 || (!name.isEmpty && name != "." && name != ".." && !name.utf8.contains(47) && !name.utf8.contains(0)) else{throw IndexFailure.invalid}
                var item=Item(name:name,info:info,parent:owner)
                item.excluded=data[at+2] != 0
                let id=t.add(item)
                if owner<0{owner=0;seen.insert(info.ino)}
                else if info.folder && ![ELOOP,EXDEV].contains(info.error) && !item.excluded{
                    guard seen.insert(info.ino).inserted else{throw IndexFailure.invalid}
                    queue.append(id)
                }
                at+=fixed+length
            }
        }
        try read(-1,0)
        while k<queue.count{let id=queue[k];k+=1;try read(id,Int64(bitPattern:t.nodes[id].info.ino))}
        guard t.nodes.count==count,let f=t.nodes.first?.info else{return nil}
        if checkRoot{let now=ds_info(root);guard f.ino==now.ino,f.dev==now.dev else{return nil}}
        t.aggregate();return t
    }
}
struct Cache:Sendable {
    var folder:URL
    var file:String{folder.appendingPathComponent("current-v3.sqlite").path}
    // Startup reads only our own SQLite header row. In particular, never stat or resolve the saved root.
    func summary()->IndexSummary? {
        var db:OpaquePointer?,q:OpaquePointer?
        defer{sqlite3_finalize(q);sqlite3_close(db)}
        guard sqlite3_open_v2(file,&db,SQLITE_OPEN_READONLY|SQLITE_OPEN_NOFOLLOW,nil)==SQLITE_OK,
            sqlite3_exec(db,"PRAGMA trusted_schema=OFF",nil,nil,nil)==SQLITE_OK,
            sqlite3_prepare_v2(db,"SELECT root,n FROM state LIMIT 1",-1,&q,nil)==SQLITE_OK,
            sqlite3_step(q)==SQLITE_ROW,let text=sqlite3_column_text(q,0) else{return nil}
        let name=String(cString:text),count=Int(sqlite3_column_int64(q,1))
        guard count>0,name.hasPrefix("/"),lexicalPath(name)==name else{return nil}
        return IndexSummary(path:name,count:count)
    }
    /// The last scan for display at startup. Reads the index file only.
    func restore()->Tree?{
        guard summary() != nil else{return nil}
        return try? StorageIndex(file).load(checkRoot:false)
    }
    func connect() throws->StorageIndex{
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        return try StorageIndex(file)
    }
    func update(_ tree:Tree,_ control:Control)throws{
        // Earlier versions used another record layout. These are this app's own replaceable caches.
        for old in ["current-v1.sqlite","current-v2.sqlite"]{unlink(folder.appendingPathComponent(old).path)}
        do{_=try connect().save(tree,control:control)}catch is IndexFailure{
            let temp=folder.appendingPathComponent(UUID().uuidString).path
            do{
                _=try StorageIndex(temp).save(tree,control:control)
                guard rename(temp,file)==0 else{throw IndexFailure.database}
            }catch{
                // A full disk or a cancelled scan must not leave a partial copy behind.
                for end in ["","-journal"]{unlink(temp+end)}
                throw error
            }
        }
    }
}
