import XCTest
import SQLite3
final class IndexTests:XCTestCase{
    private func describe(_ t:Tree)->[String]{
        t.nodes.indices.map{i in let n=t.nodes[i];return "\(t.path(i))|\(n.info.ino)|\(n.info.modified)|\(n.logical)|\(n.allocated)|\(n.possible)|\(n.info.error)|\(n.partial)|\(n.excluded)"}.sorted()
    }
    func testOnlyChangedFoldersAreWritten()throws{
        let f=try Fixture()
        for d in 0..<30{for i in 0..<5{try f.write("tree/d\(d)/f\(i)",Data(count:d*10+i))}}
        try f.folder("tree/empty")
        let cache=Cache(folder:f.url("index")),root=try f.folder("tree").path
        let first=try Scanner().scan(root)
        XCTAssertEqual(try cache.connect().save(first),31)
        let loaded=try XCTUnwrap(cache.connect().load(root))
        XCTAssertEqual(describe(loaded),describe(first));XCTAssertEqual(loaded.version,first.version)
        try f.write("tree/d3/new",Data(count:9000));try f.fm.removeItem(at:f.url("tree/d7"));try f.write("tree/empty/x")
        var change=Changes()
        for p in ["tree/d3/new","tree/d7","tree/empty/x"]{change.add(f.url(p).path,0)}
        let next=try Scanner().scan(root,reuse:loaded,dirty:change.paths)
        XCTAssertEqual(describe(next),describe(try Scanner().scan(root)))
        XCTAssertLessThanOrEqual(try cache.connect().save(next),4)
        XCTAssertEqual(describe(try XCTUnwrap(cache.connect().load(root))),describe(next))
        // A tree with another origin replaces everything.
        XCTAssertEqual(try cache.connect().save(try Scanner().scan(root)),31)
    }
    func testChangedFolderCanBeVerifiedAfterUpdate()throws{
        let f=try Fixture()
        try f.write("keep/a");try f.write("keep/sub/b")
        let old=try f.scan()
        Thread.sleep(forTimeInterval:0.02)
        try f.write("keep/sub/c")
        var change=Changes();change.add(f.url("keep/sub/c").path,0)
        let t=try Scanner().scan(f.dir.path,reuse:old,dirty:change.paths),id=try f.id("keep/sub",t)
        XCTAssertTrue(t.nodes[id].info.same(ds_info(f.url("keep/sub").path)))
        XCTAssertNoThrow(try TrashPlan.prepare(t,[id]))
    }
    func testDamagedRecordIsRejected()throws{
        let f=try Fixture()
        try f.write("tree/a/b")
        let cache=Cache(folder:f.url("index")),root=f.url("tree").path
        try cache.update(Scanner().scan(root),Control())
        var db:OpaquePointer?
        XCTAssertEqual(sqlite3_open(cache.file,&db),SQLITE_OK);defer{sqlite3_close(db)}
        XCTAssertEqual(sqlite3_exec(db,"UPDATE folders SET data=substr(data,1,length(data)-2)",nil,nil,nil),SQLITE_OK)
        XCTAssertThrowsError(try cache.connect().load(root))
        let token=Control();token.cancel()
        XCTAssertThrowsError(try cache.connect().save(try Scanner().scan(root),control:token))
    }
    func testFailedReplacementLeavesNothingBehind()throws{
        let f=try Fixture();try f.write("tree/a/b")
        let t=try Scanner().scan(f.url("tree").path),cache=Cache(folder:f.url("index"))
        try f.write("index/current-v3.sqlite",Data(repeating:65,count:9000))
        let token=Control();token.cancel()
        for _ in 0..<2{XCTAssertThrowsError(try cache.update(t,token))}
        XCTAssertEqual(try f.fm.contentsOfDirectory(atPath:cache.folder.path),["current-v3.sqlite"])
        try cache.update(t,Control())
        XCTAssertEqual(try f.fm.contentsOfDirectory(atPath:cache.folder.path),["current-v3.sqlite"]);XCTAssertEqual(try cache.connect().load()?.nodes.count,t.nodes.count)
    }
    func testErrorsSurviveReload()throws{
        let f=try Fixture()
        try f.write("tree/closed/x");try f.write("tree/skipped/y");try f.write("tree/z")
        let path=f.url("tree/closed").path
        guard chmod(path,0)==0 else{throw XCTSkip("Cannot restrict synthetic fixture")}
        defer{_ = chmod(path,0o700)}
        let root=f.url("tree").path,cache=Cache(folder:f.url("index"))
        let t=try Scanner(skip:f.url("tree/skipped").path).scan(root)
        try cache.update(t,Control())
        let back=try XCTUnwrap(cache.connect().load(root))
        XCTAssertEqual(describe(back),describe(t));XCTAssertEqual(back.denied,1)
    }
    func testProgressSnapshotsStaySmallAndKeepOpenFolder()throws{
        let f=try Fixture()
        for i in 0..<40{try f.write("a/b/c/d/e/f\(i)",Data(count:5000))}
        let t=try f.scan(),open=f.url("a/b/c/d/e").path
        let small=t.outline(depth:2,open:nil)
        XCTAssertEqual(small.nodes.count,3);XCTAssertEqual(small.files,40);XCTAssertEqual(small.folders,t.folders)
        XCTAssertEqual(small.nodes[0].allocated,t.nodes[0].allocated);XCTAssertTrue(small.nodes[2].deferred)
        let wide=t.outline(depth:2,open:open)
        XCTAssertNotNil(wide.lookup(open+"/f3"))
        for i in wide.nodes.indices.dropFirst(){XCTAssertLessThan(wide.nodes[i].parent,i)}
    }
}
final class ItemStoreTests:XCTestCase{
    private func item(_ k:Int)->Item{Item(name:"a name longer than fifteen bytes \(k)",info:DSInfo(),parent:k-1)}
    func testCopiesAreIndependent(){
        var a=ItemStore()
        for k in 0..<5000{a.append(item(k))}
        let b=a
        a[7].name="changed";a.append(item(5000))
        XCTAssertEqual(b.count,5000);XCTAssertEqual(a.count,5001)
        XCTAssertEqual(b[7].name,item(7).name);XCTAssertEqual(a[7].name,"changed");XCTAssertEqual(a[4999].parent,4998)
        var c=b;c.reserveCapacity(100_000);c[0].name="c"
        XCTAssertEqual(b[0].name,item(0).name);XCTAssertEqual(c.last?.name,item(4999).name)
        XCTAssertTrue(ItemStore().isEmpty);XCTAssertNil(ItemStore().first);XCTAssertEqual(a.indices.count,5001)
    }
    func testWritingDoesNotCopyAndMemoryIsReturned(){
        func used()->Int{
            var info=task_vm_info_data_t(),n=mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size/MemoryLayout<natural_t>.size)
            _=withUnsafeMutablePointer(to:&info){p in p.withMemoryRebound(to:integer_t.self,capacity:Int(n)){task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&n)}}
            return Int(info.phys_footprint)
        }
        for _ in 0..<3{
            var a=ItemStore();a.reserveCapacity(300_000)
            for k in 0..<300_000{var i=item(0);i.parent=k;a.append(i)}
            let start=Date()
            for k in a.indices{a[k].possible=Int64(k)}
            XCTAssertLessThan(Date().timeIntervalSince(start),2,"Each write must not copy the whole store")
            // 300,000 items of 96 bytes. The allocator would keep a block of this size after it is freed.
            let held=used();a=ItemStore()
            XCTAssertGreaterThan(held-used(),25_000_000)
        }
    }
}
