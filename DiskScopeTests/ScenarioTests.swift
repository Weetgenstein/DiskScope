import XCTest
import Network
/// Remaining scenarios of section 14 of the specification, each on its own disposable data.
final class ScenarioTests:XCTestCase{
    func testLongPathsBeyondKernelLimit()throws{
        let f=try Fixture(),part=String(repeating:"n",count:200)
        var fd=Darwin.open(f.dir.path,O_RDONLY|O_DIRECTORY),path=f.dir.path
        XCTAssertGreaterThanOrEqual(fd,0)
        for _ in 0..<9{
            XCTAssertEqual(mkdirat(fd,part,0o700),0)
            let next=openat(fd,part,O_RDONLY|O_DIRECTORY);close(fd);fd=next;path+="/"+part
        }
        let file=openat(fd,"leaf",O_CREAT|O_WRONLY,0o600);XCTAssertEqual(write(file,"hello",5),5);close(file);close(fd)
        defer{_=try? removeDeep(f.dir.path,part,9)}
        XCTAssertGreaterThan(path.utf8.count,1800)
        let t=try f.scan()
        XCTAssertEqual(t.errors,0);XCTAssertEqual(t.files,1);XCTAssertEqual(t.folders,10)
        let id=try XCTUnwrap(t.lookup(path+"/leaf"))
        XCTAssertTrue(t.nodes[id].info.same(ds_info(path+"/leaf")))
        XCTAssertEqual(try LocalReader(t,id).data(),Data("hello".utf8))
    }
    private func removeDeep(_ base:String,_ part:String,_ depth:Int)throws{
        // Foundation cannot address these paths either, so the chain is removed from the inside.
        for level in stride(from:depth,through:1,by:-1){
            var fd=Darwin.open(base,O_RDONLY|O_DIRECTORY)
            for _ in 1..<level{let n=openat(fd,part,O_RDONLY|O_DIRECTORY);close(fd);fd=n}
            if level==depth{let n=openat(fd,part,O_RDONLY|O_DIRECTORY);unlinkat(n,"leaf",0);close(n)}
            unlinkat(fd,part,AT_REMOVEDIR);close(fd)
        }
    }
    /// Reads names and sizes of small, non-personal system folders. Nothing is opened for content.
    func testFirmlinksLeadToTheDataVolume()throws{
        guard ds_info("/usr/libexec/cups").error==0 else{throw XCTSkip("No firmlinks on this system")}
        let t=try Scanner().scan("/usr/libexec"),cups=try XCTUnwrap(t.lookup("/usr/libexec/cups"))
        XCTAssertEqual(t.nodes[cups].info.error,0);XCTAssertGreaterThanOrEqual(t.nodes[cups].first,0)
        XCTAssertTrue(t.nodes[cups].info.same(ds_info("/usr/libexec/cups")))
        let volumes=try Scanner().scan("/System/Volumes"),data=try XCTUnwrap(volumes.lookup("/System/Volumes/Data"))
        XCTAssertTrue(volumes.nodes[data].excluded);XCTAssertEqual(volumes.nodes[data].first,-1)
    }
    func testDeepNesting()throws{
        let f=try Fixture(),deep=(0..<300).map{"d\($0%10)"}.joined(separator:"/")
        try f.write(deep+"/end",Data(count:7000))
        let t=try f.scan()
        XCTAssertEqual(t.folders,301);XCTAssertEqual(t.nodes[0].logical,7000)
        XCTAssertEqual(SunburstLayout.shapes(MapSource(tree:t,metric:.logical,hidden:true),folder:0).count,5)
    }
    func testLargeSingleFile()throws{
        let f=try Fixture(),size=300_000_000
        try f.write("one.bin",Data(repeating:3,count:size))
        let t=try f.scan(),i=try f.id("one.bin",t)
        XCTAssertEqual(t.nodes[i].logical,Int64(size));XCTAssertGreaterThanOrEqual(t.nodes[i].allocated,Int64(size))
    }
    func testFilesChangeWhileScanning()throws{
        let f=try Fixture()
        for d in 0..<60{for i in 0..<40{try f.write("d\(d)/f\(i)")}}
        let stop=Control(),done=expectation(description:"writer finished")
        let dir=f.dir
        DispatchQueue.global().async{
            let fm=FileManager.default;var n=0
            while !stop.cancelled{
                let d=n%60,i=n%40
                try? fm.removeItem(at:dir.appendingPathComponent("d\(d)/f\(i)"))
                try? fm.moveItem(at:dir.appendingPathComponent("d\((d+7)%60)/f\((i+1)%40)"),to:dir.appendingPathComponent("d\(d)/moved\(n)"))
                try? fm.moveItem(at:dir.appendingPathComponent("d\((d+3)%60)"),to:dir.appendingPathComponent("x\(n)"))
                try? fm.moveItem(at:dir.appendingPathComponent("x\(n)"),to:dir.appendingPathComponent("d\((d+3)%60)"))
                n+=1
            }
            done.fulfill()
        }
        for _ in 0..<40{
            let t=try f.scan()
            XCTAssertEqual(t.denied,0)
            XCTAssertEqual(t.nodes[0].partial,t.errors>0,"A vanished folder must be reported as incomplete")
            for i in t.nodes.indices.dropFirst(){XCTAssertGreaterThanOrEqual(t.nodes[i].allocated,0)}
        }
        stop.cancel();wait(for:[done],timeout:10)
        let final=try f.scan();XCTAssertEqual(final.errors,0)
        XCTAssertEqual(final.nodes.count-1,f.fm.enumerator(atPath:f.dir.path)?.allObjects.count)
    }
    /// Uses a private disk image, so no real disk is ejected.
    @MainActor func testVolumeDisconnects()async throws{
        let f=try Fixture(),image=f.url("disk.dmg").path,mount=try f.folder("mount").path
        func run(_ args:[String])throws->Int32{
            let p=Process();p.executableURL=URL(fileURLWithPath:"/usr/bin/hdiutil");p.arguments=args;p.standardOutput=FileHandle.nullDevice;p.standardError=FileHandle.nullDevice
            try p.run();p.waitUntilExit();return p.terminationStatus
        }
        guard try run(["create","-size","20m","-fs","APFS","-volname","DiskScopeTest",image])==0,try run(["attach","-nobrowse","-mountpoint",mount,image])==0 else{throw XCTSkip("Disk images unavailable")}
        var attached=true
        defer{if attached{_=try? run(["detach","-force",mount])}}
        try Data(count:50_000).write(to:URL(fileURLWithPath:mount+"/inside"))
        // The folder above does not count another volume by itself.
        let outer=try Scanner().scan(f.dir.path),point=try XCTUnwrap(outer.lookup(mount))
        XCTAssertEqual(outer.nodes[point].info.error,EXDEV);XCTAssertNil(outer.lookup(mount+"/inside"));XCTAssertEqual(outer.errors,0)
        let m=Workspace(isolated:true);defer{m.shutdown()}
        m.scan(mount)
        for _ in 0..<400 where m.busy != nil || m.verification == .scanning{try await Task.sleep(for:.milliseconds(20))}
        XCTAssertNotNil(m.tree.lookup(mount+"/inside"))
        XCTAssertEqual(try run(["detach","-force",mount]),0);attached=false
        // The earlier result stays, with a note. Asking for an update finds out that the disk is gone.
        for _ in 0..<600 where !m.pending.gone{try await Task.sleep(for:.milliseconds(20))}
        XCTAssertTrue(m.changed);XCTAssertNotNil(m.tree.lookup(mount+"/inside"));m.update()
        for _ in 0..<600 where m.verification != .incomplete{try await Task.sleep(for:.milliseconds(20))}
        XCTAssertEqual(m.incompleteReason,L("location unavailable, showing the last scan","位置不可用，显示上次结果"))
        XCTAssertEqual(m.verification,.incomplete);XCTAssertNotNil(m.warning);XCTAssertFalse(m.canAnalyze && m.warning==nil)
        XCTAssertThrowsError(try TrashPlan.prepare(m.tree,[try XCTUnwrap(m.tree.lookup(mount+"/inside"))]))
    }
    @MainActor func testUnknownCapacityIsNotShownAsFull(){
        XCTAssertNil(Workspace.reported(0,0));XCTAssertNil(Workspace.reported(0,nil));XCTAssertEqual(Workspace.reported(0,100),0);XCTAssertEqual(Workspace.reported(40,100),40)
    }
    func testLocalModelServer()async throws{
        let server=try StubServer(reply:#"{"choices":[{"message":{"content":" A disk image. "}}]}"#);defer{server.stop()}
        let port=try await server.start()
        let p=try ServerProvider(kind:.local,address:"http://127.0.0.1:\(port)/v1/chat/completions",model:"demo",key:nil)
        let answer=try await p.answer(AIRequest(instructions:"rules",message:"Kind: file"))
        XCTAssertEqual(answer.text,"A disk image.")
        let sent=server.received
        XCTAssertTrue(sent.hasPrefix("POST /v1/chat/completions"));XCTAssertTrue(sent.contains("Kind: file"));XCTAssertFalse(sent.contains("Authorization"));XCTAssertFalse(sent.contains(NSUserName()))
    }
    func testRedirectAndErrorsAreRefused()async throws{
        let other=try StubServer(reply:"{}");defer{other.stop()};let target=try await other.start()
        for (status,expected) in [("302 Found\r\nLocation: http://127.0.0.1:\(target)/",AIFailure.redirected),("401 Unauthorized",.http(401)),("200 OK",.emptyAnswer)]{
            let server=try StubServer(reply:"{}",status:status);defer{server.stop()};let port=try await server.start()
            do{_=try await ServerProvider(kind:.local,address:"http://localhost:\(port)/",model:"m",key:nil).answer(AIRequest(instructions:"",message:"secret"));XCTFail()}
            catch{XCTAssertEqual(error as? AIFailure,expected)}
        }
        XCTAssertEqual(other.received,"")
    }
    func testEndlessAnswerIsCutOff()async throws{
        let server=try StubServer(reply:"",endless:true);defer{server.stop()};let port=try await server.start()
        do{_=try await ServerProvider(kind:.local,address:"http://localhost:\(port)/",model:"m",key:nil).answer(AIRequest(instructions:"",message:""));XCTFail()}
        catch{XCTAssertEqual(error as? AIFailure,.emptyAnswer)}
        XCTAssertLessThan(server.sent,40,"Megabytes taken from the server")
    }
}
/// Answers one request on the loopback interface.
final class StubServer:@unchecked Sendable{
    private let listener:NWListener,reply:String,status:String,lock=NSLock()
    private var text="",megabytes=0
    private let endless:Bool
    /// Megabytes accepted by the other side when the answer has no end. The server gives up at 200.
    var sent:Int{lock.withLock{megabytes}}
    var received:String{lock.withLock{text}}
    init(reply:String,status:String="200 OK",endless:Bool=false)throws{
        self.endless=endless
        let options=NWParameters.tcp;options.requiredInterfaceType = .loopback
        listener=try NWListener(using:options);self.reply=reply;self.status=status
    }
    func stop(){listener.cancel()}
    func start()async throws->UInt16{
        listener.newConnectionHandler={[self] c in c.start(queue:.global());receive(c,Data())}
        return try await withCheckedThrowingContinuation{k in
            listener.stateUpdateHandler={[self] state in
                switch state{
                case .ready:listener.stateUpdateHandler=nil;k.resume(returning:listener.port?.rawValue ?? 0)
                case .failed(let error):listener.stateUpdateHandler=nil;k.resume(throwing:error)
                default:break
                }
            }
            listener.start(queue:.global())
        }
    }
    private func receive(_ c:NWConnection,_ old:Data){
        c.receive(minimumIncompleteLength:1,maximumLength:65536){[self] data,_,end,_ in
            let all=old+(data ?? Data()),s=String(decoding:all,as:UTF8.self)
            let parts=s.components(separatedBy:"\r\n\r\n")
            let need=parts[0].lowercased().components(separatedBy:"content-length: ").dropFirst().first.flatMap{Int($0.prefix{$0.isNumber})} ?? 0
            guard parts.count>1,parts.dropFirst().joined(separator:"\r\n\r\n").utf8.count>=need || end else{if !end{receive(c,all)};return}
            lock.withLock{text=s}
            if endless{
                c.send(content:Data("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\n\r\n".utf8),completion:.contentProcessed{[self] _ in flood(c)});return
            }
            c.send(content:Data("HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(reply.utf8.count)\r\nConnection: close\r\n\r\n\(reply)".utf8),completion:.contentProcessed{_ in c.cancel()})
        }
    }
    private func flood(_ c:NWConnection){
        c.send(content:Data(repeating:32,count:1_000_000),completion:.contentProcessed{[self] error in
            if error==nil,lock.withLock({megabytes+=1;return megabytes})<200{flood(c)}else{c.cancel()}
        })
    }
}
