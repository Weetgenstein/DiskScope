import XCTest
final class IntelligenceTests:XCTestCase{
    func testClaudeDiskImage()throws{
        let f=try Fixture(),path="Library/Application Support/Claude/vm_bundles/rootfs.img"
        var block=Data(count:1200);block.replaceSubrange(0x438..<0x43a,with:[0x53,0xef])
        try f.write(path,block)
        let handle=try FileHandle(forWritingTo:f.url(path))
        try handle.truncate(atOffset:10_740_000_000);try handle.close()
        let t=try f.scan(),id=try f.id(path,t),e=FileExplainer.explain(t,id)
        XCTAssertEqual(t.nodes[id].logical,10_740_000_000);XCTAssertLessThan(t.nodes[id].allocated,1_000_000)
        XCTAssertEqual(e.what,L("Virtual machine disk image","虚拟机磁盘镜像"))
        XCTAssertTrue(e.size.contains("10.74 GB"))
        XCTAssertEqual(e.owner,"Claude");XCTAssertEqual(e.ownerConfidence,.possible)
        XCTAssertTrue(e.evidence.contains{$0.verified && $0.text.contains("ext4")})
        XCTAssertNotEqual(e.advice,.rebuildable)
    }
    func testCacheDataSystemAndUnknown()throws{
        let f=try Fixture()
        try f.write("Library/Caches/org.demo/blob.bin");try f.write("Library/Application Support/Demo/history.sqlite",Data("SQLite format 3\0aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa".utf8))
        try f.write("notes.qqz")
        try f.write("web/node_modules/a/b.js")
        var t=try f.scan()
        func explain(_ p:String)throws->Explanation{FileExplainer.explain(t,try f.id(p,t))}
        XCTAssertEqual(try explain("Library/Caches/org.demo/blob.bin").advice,.rebuildable)
        let data=try explain("Library/Application Support/Demo/history.sqlite")
        XCTAssertEqual(data.advice,.keep);XCTAssertEqual(data.regenerable,false)
        XCTAssertEqual(try explain("web/node_modules").regenerable,true)
        let other=try explain("notes.qqz")
        XCTAssertNil(other.regenerable);XCTAssertFalse(other.uncertainty.isEmpty);XCTAssertEqual(other.advice,.review)
        // Unreadable and shared items are never offered for removal.
        let blocked=try f.id("Library/Caches/org.demo/blob.bin",t);t.nodes[blocked].info.error=EACCES
        XCTAssertEqual(FileExplainer.explain(t,blocked).advice,.keep)
        let shared=FileExplainer.Owner(name:"A",bundleID:"a",confidence:.confirmed,evidence:["x"],shared:true)
        XCTAssertEqual(FileExplainer.explain(t,try f.id("Library/Caches/org.demo",t),owner:shared).advice,.keep)
    }
    func testRequestHidesIdentityUntilChosen()throws{
        let f=try Fixture(),name="Secret plan for Ada.sqlite"
        try f.write("Library/Application Support/Claude/"+name)
        let t=try f.scan(),id=try f.id("Library/Application Support/Claude/"+name,t),e=FileExplainer.explain(t,id)
        let plain=AIRequest.build(t,id,e,AISharing(),chinese:false)
        for word in ["Ada","Secret",f.dir.path,"Claude",NSUserName()]{XCTAssertFalse((plain.message+plain.instructions).contains(word),word)}
        let open=AIRequest.build(t,id,e,AISharing(name:true,path:true,application:true),chinese:true,home:f.dir.path)
        XCTAssertTrue(open.message.contains("Name: "+name));XCTAssertTrue(open.message.contains("Path: ~/Library"));XCTAssertTrue(open.message.contains("Claude"))
        XCTAssertFalse(open.message.contains(f.dir.path))
    }
    func testRequestFromTheDataVolumeHidesTheAccount()throws{
        let f=try Fixture();try f.write("x.txt")
        let root="/System/Volumes/Data"+f.dir.path
        guard ds_info(root).error==0 else{throw XCTSkip("No separate data volume on this system")}
        let t=try Scanner().scan(root),id=try XCTUnwrap(t.lookup(root+"/x.txt"))
        XCTAssertTrue(AIRequest.build(t,id,FileExplainer.explain(t,id),AISharing(path:true),chinese:false,home:f.dir.path).message.contains("Path: ~/x.txt"))
    }
    func testDestinationIsNamed(){
        var s=AISettings();XCTAssertNil(s.destination)
        s.kind = .apple;XCTAssertNil(s.destination)
        s.kind = .local;s.localModel="m";XCTAssertEqual(s.destination,"http://localhost:11434/v1/chat/completions · m")
        s.kind = .external;s.externalAddress=" https://ai.example/v1 ";s.externalModel="big";XCTAssertEqual(s.destination,"https://ai.example/v1 · big")
    }
    /// Stand-ins for the keychain, so the real one is not touched.
    func testKeychainFailuresAreReported(){
        final class Calls:@unchecked Sendable{var list=[String]()}
        let calls=Calls()
        func store(_ update:OSStatus,_ add:OSStatus,_ delete:OSStatus)->KeyStore{
            calls.list=[]
            return KeyStore(service:"test",update:{_,_ in calls.list.append("update");return update},add:{_ in calls.list.append("add");return add},delete:{_ in calls.list.append("delete");return delete})
        }
        XCTAssertFalse(store(0,0,errSecAuthFailed).write(""));XCTAssertTrue(store(0,0,errSecItemNotFound).write(""));XCTAssertTrue(store(0,0,errSecSuccess).write(""))
        XCTAssertTrue(store(errSecSuccess,errSecAuthFailed,0).write("k"));XCTAssertEqual(calls.list,["update"])
        XCTAssertTrue(store(errSecItemNotFound,errSecSuccess,0).write("k"));XCTAssertEqual(calls.list,["update","add"])
        // A refused replacement keeps the old key instead of deleting it first.
        XCTAssertFalse(store(errSecAuthFailed,errSecSuccess,0).write("k"));XCTAssertEqual(calls.list,["update"])
    }
    func testOfflineDefaultAndAddressRules()async throws{
        let suite="DiskScope-test-"+UUID().uuidString,d=try XCTUnwrap(UserDefaults(suiteName:suite));defer{d.removePersistentDomain(forName:suite)}
        XCTAssertEqual(AISettings.load(d).kind,.off)
        do{_=try await AISettings().provider().answer(AIRequest(instructions:"",message:""));XCTFail()}catch{XCTAssertEqual(error as? AIFailure,.disabled)}
        func refused(_ kind:AIKind,_ address:String,_ key:String?="k")->AIFailure?{
            do{_=try ServerProvider(kind:kind,address:address,model:"m",key:key);return nil}catch{return error as? AIFailure}
        }
        XCTAssertNil(refused(.local,"http://localhost:1/v1"));XCTAssertEqual(refused(.local,"http://example.com/v1"),.invalidEndpoint)
        XCTAssertEqual(refused(.local,"http://localhost.example.com/"),.invalidEndpoint)
        XCTAssertEqual(refused(.external,"http://example.com/v1"),.invalidEndpoint);XCTAssertEqual(refused(.external,"https://example.com/v1",nil),.missingKey)
        XCTAssertNil(refused(.external,"https://example.com/v1"));XCTAssertEqual(refused(.external,"https://user@example.com/v1"),.invalidEndpoint)
        var s=AISettings();s.kind = .external;s.externalModel="m";s.save(d)
        XCTAssertEqual(AISettings.load(d),s)
    }
}
