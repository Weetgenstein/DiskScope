import XCTest
/// Builds minimal Mach-O headers so the parser is tested without running a compiler.
enum MachOFixture{
    static func image(type:UInt32,id:String?=nil,loads:[(UInt32,String)]=[],rpaths:[String]=[],cpu:UInt32=0x0100000c)->Data{
        var commands=Data(),count:UInt32=0
        func add(_ command:UInt32,_ text:String,_ header:Int){
            var body=Data(text.utf8);body.append(0)
            while (header+body.count)%8 != 0{body.append(0)}
            var c=Data();for v in [command,UInt32(header+body.count),UInt32(header)]{c.append(word(v))}
            c.append(Data(count:header-12));c.append(body);commands.append(c);count+=1
        }
        if let id{add(0xd,id,24)}
        for (command,path) in loads{add(command,path,24)}
        for path in rpaths{add(0x8000001c,path,12)}
        var head=Data()
        for v in [0xfeedfacf,cpu,0,type,count,UInt32(commands.count),0,0]{head.append(word(v))}
        return head+commands
    }
    static func word(_ v:UInt32)->Data{withUnsafeBytes(of:v.littleEndian){Data($0)}}
    static func big(_ v:UInt32)->Data{withUnsafeBytes(of:v.bigEndian){Data($0)}}
    static func universal(_ images:[(UInt32,Data)])->Data{
        var offset=4096,table=big(0xcafebabe)+big(UInt32(images.count)),body=Data()
        for (cpu,data) in images{
            table+=big(cpu)+big(0)+big(UInt32(offset))+big(UInt32(data.count))+big(12)
            body+=data+Data(count:4096-data.count%4096);offset=4096+body.count
        }
        return table+Data(count:4096-table.count)+body
    }
    static let load:UInt32=0xc,weak:UInt32=0x80000018,reexport:UInt32=0x8000001f
}
final class DependencyTests:XCTestCase{
    func testLoadCommandsAndRunPaths()throws{
        let f=try Fixture()
        try f.app("Editor","org.demo.editor")
        let main="Applications/Editor.app/Contents/MacOS/Editor",folder="Applications/Editor.app/Contents/Frameworks/"
        func program(_ cpu:UInt32)->Data{MachOFixture.image(type:2,loads:[(MachOFixture.load,"@rpath/libone.dylib"),(MachOFixture.load,"@executable_path/../Frameworks/libtwo.dylib"),(MachOFixture.weak,"@rpath/liboptional.dylib"),(MachOFixture.load,"@rpath/libgone.dylib"),(MachOFixture.load,"/usr/lib/libSystem.B.dylib")],rpaths:["@loader_path/../Frameworks"],cpu:cpu)}
        try f.write(main,MachOFixture.universal([(0x01000007,program(0x01000007)),(0x0100000c,program(0x0100000c))]))
        try f.write(folder+"libone.dylib",MachOFixture.image(type:6,id:"@rpath/libone.dylib",loads:[(MachOFixture.reexport,"@loader_path/libtwo.dylib"),(MachOFixture.load,"@rpath/libtwo.dylib")]))
        try f.write(folder+"libtwo.dylib",MachOFixture.image(type:6,id:"@rpath/libtwo.dylib"))
        let t=try f.scan(),graph=try DependencyAnalyzer().index(t)
        XCTAssertEqual(graph.binaries,3)
        let report=DependencyAnalyzer.inspect(t,try f.id(main,t),graph:graph)
        XCTAssertEqual(report.architectures,["arm64","x86_64"])
        XCTAssertEqual(report.uses.map(\.state),[.found,.found,.absentOptional,.missing,.system])
        XCTAssertEqual(report.broken.map(\.target),["@rpath/libgone.dylib"])
        let library=DependencyAnalyzer.inspect(t,try f.id(folder+"libtwo.dylib",t),graph:graph)
        XCTAssertEqual(Set(library.usedBy.map(\.source)),[f.url(main).path,f.url(folder+"libone.dylib").path])
        XCTAssertEqual(graph.shared.first?.users,2)
        // The bundle reports the main program, and files inside it are not listed as outside users.
        let bundle=DependencyAnalyzer.inspect(t,try f.id("Applications/Editor.app",t),graph:graph)
        XCTAssertEqual(bundle.uses.count,5);XCTAssertTrue(bundle.usedBy.isEmpty)
        XCTAssertFalse(bundle.limits.isEmpty)
    }
    func testSharedLibraryBetweenApps()throws{
        let f=try Fixture(),shared="Library/Frameworks/libshared.dylib"
        try f.write(shared,MachOFixture.image(type:6,id:f.url(shared).path))
        for name in ["A","B"]{
            try f.app(name,"org.demo."+name)
            try f.write("Applications/\(name).app/Contents/MacOS/\(name)",MachOFixture.image(type:2,loads:[(MachOFixture.load,f.url(shared).path)]))
        }
        let t=try f.scan(),graph=try DependencyAnalyzer().index(t)
        XCTAssertEqual(graph.shared.map(\.users),[2])
        XCTAssertEqual(DependencyAnalyzer.inspect(t,try f.id(shared,t),graph:graph).usedBy.count,2)
        XCTAssertFalse(DependencyAnalyzer.inspect(t,try f.id(shared,t)).indexed)
    }
    func testLexicalPath(){
        for (raw,clean) in ["/a/./b//c/":"/a/b/c","/a/../../b/..":"/","a/b":"/a/b","/é/日本/../x":"/é/x","/.../..a":"/.../..a","":"/"]{XCTAssertEqual(lexicalPath(raw),clean,raw)}
    }
    func testUnknownLoaderIsNotCalledMissing()throws{
        let f=try Fixture()
        try f.write("plug/libalone.dylib",MachOFixture.image(type:6,loads:[(MachOFixture.load,"@rpath/libhost.dylib"),(MachOFixture.load,"@executable_path/libmain.dylib"),(MachOFixture.load,f.url("none.dylib").path)]))
        let t=try f.scan()
        XCTAssertEqual(DependencyAnalyzer.inspect(t,try f.id("plug/libalone.dylib",t)).uses.map(\.state),[.unresolved,.unresolved,.missing])
    }
    func testDamagedAndForeignFiles()throws{
        let f=try Fixture()
        let good=MachOFixture.image(type:6,loads:[(MachOFixture.load,"/a")])
        var oversized=good;oversized.replaceSubrange(36..<40,with:MachOFixture.word(0xfffffff0))
        var truncated=good;truncated.removeLast(8)
        try f.write("bad1.dylib",oversized);try f.write("bad2.dylib",truncated)
        try f.write("class.dylib",MachOFixture.big(0xcafebabe)+MachOFixture.big(65)+Data(count:64))
        try f.write("text.dylib",Data(repeating:65,count:200))
        XCTAssertThrowsError(try MachO.read(LocalReader(path:f.url("bad1.dylib").path)))
        XCTAssertThrowsError(try MachO.read(LocalReader(path:f.url("bad2.dylib").path)))
        XCTAssertTrue(try MachO.read(LocalReader(path:f.url("class.dylib").path)).isEmpty)
        XCTAssertTrue(try MachO.read(LocalReader(path:f.url("text.dylib").path)).isEmpty)
        XCTAssertEqual(try DependencyAnalyzer().index(f.scan()).unreadable,2)
    }
    /// A small crafted file can name millions of combinations. Real programs list a few dozen search paths.
    func testCraftedSearchPathsAreLimited()throws{
        final class Count:@unchecked Sendable{var n=0}
        func states(_ loads:Int,_ paths:[String])throws->(Int,Set<Reference.State>){
            let f=try Fixture(),count=Count()
            try f.write("tool",MachOFixture.image(type:2,loads:(0..<loads).map{(MachOFixture.load,"@rpath/l\($0)")},rpaths:paths))
            let image=try XCTUnwrap(MachO.read(LocalReader(path:f.url("tool").path)).first)
            var resolver=LibraryResolver(executable:"/none/tool");resolver.exists={_ in count.n+=1;return false}
            let found=Set(image.loads.map{resolver.resolve($0,in:image,at:"/none/tool").state})
            return (count.n,found)
        }
        // An unusually large but plausible program is still answered completely.
        let normal=try states(200,(0..<60).map{"@loader_path/r\($0)"})
        XCTAssertEqual(normal.0,200*61);XCTAssertEqual(normal.1,[.missing])
        let crafted=try states(400,(0..<400).map{"@loader_path/r\($0)"})
        XCTAssertLessThan(crafted.0,30_000);XCTAssertEqual(crafted.1,[.missing,.unresolved],"An unchecked library must not be called missing")
        // Long paths and paths that cannot be resolved use up the same allowance.
        let long=try states(300,(0..<300).map{"/"+String(repeating:"a/",count:480)+"\($0)"})
        XCTAssertLessThan(long.0,6_000);XCTAssertTrue(long.1.contains(.unresolved))
        XCTAssertEqual(try states(300,(0..<300).map{"@unknown/\($0)"}).1,[.unresolved])
    }
    func testOversizedPathsAndRepeatedSlicesAreRefused()throws{
        let f=try Fixture()
        try f.write("long",MachOFixture.image(type:2,loads:[(MachOFixture.load,"@rpath/a")],rpaths:["/"+String(repeating:"a",count:5000)]))
        XCTAssertThrowsError(try MachO.read(LocalReader(path:f.url("long").path)))
        // Every architecture points to the same three megabytes of commands.
        let heavy=MachOFixture.image(type:2,loads:(0..<3500).map{(MachOFixture.load,"/"+String(repeating:"b",count:850)+"\($0)")})
        let count=30;var table=MachOFixture.big(0xcafebabe)+MachOFixture.big(UInt32(count))
        for _ in 0..<count{table+=MachOFixture.big(0x0100000c)+MachOFixture.big(0)+MachOFixture.big(4096)+MachOFixture.big(UInt32(heavy.count))+MachOFixture.big(12)}
        try f.write("fat",table+Data(count:4096-table.count)+heavy)
        XCTAssertThrowsError(try MachO.read(LocalReader(path:f.url("fat").path)))
    }
    func testSystemBinary()throws{
        let images=try MachO.read(LocalReader(path:"/usr/bin/true"))
        XCTAssertTrue(images.contains{$0.architecture.hasPrefix("arm64")})
        let image=try XCTUnwrap(images.first)
        let system=try XCTUnwrap(image.loads.first{$0.path=="/usr/lib/libSystem.B.dylib"})
        XCTAssertEqual(LibraryResolver(executable:"/usr/bin/true").resolve(system,in:image,at:"/usr/bin/true").state,.system)
    }
    func testLinksAndCancellation()throws{
        let f=try Fixture(),first=try f.write("bin/tool")
        try f.fm.linkItem(at:first,to:f.url("bin/other"))
        try f.fm.createSymbolicLink(atPath:f.url("good").path,withDestinationPath:"bin/tool")
        try f.fm.createSymbolicLink(atPath:f.url("lost").path,withDestinationPath:"bin/none")
        let t=try f.scan(),graph=try DependencyAnalyzer().index(t)
        XCTAssertEqual(graph.broken.map(\.source),[f.url("lost").path])
        let report=DependencyAnalyzer.inspect(t,try f.id("bin/tool",t),graph:graph)
        XCTAssertEqual(report.uses.map(\.kind),[.hardLink]);XCTAssertEqual(report.usedBy.map(\.kind),[.symbolicLink])
        XCTAssertEqual(DependencyAnalyzer.inspect(t,try f.id("lost",t)).broken.count,1)
        let token=Control();token.cancel()
        XCTAssertThrowsError(try DependencyAnalyzer(control:token).index(t))
    }
    func testPackageManagers()throws{
        let f=try Fixture()
        func json(_ path:String,_ value:[String:Any])throws{try f.write(path,JSONSerialization.data(withJSONObject:value))}
        try json("brew/Cellar/wget/1.2/INSTALL_RECEIPT.json",["runtime_dependencies":[["full_name":"openssl@3","version":"3"]]])
        try json("brew/Cellar/openssl@3/3.1/INSTALL_RECEIPT.json",["runtime_dependencies":[]])
        try f.write("brew/Cellar/openssl@3/3.1/lib/libssl.txt")
        try json("conda/envs/a/conda-meta/numpy-1.json",["name":"numpy","version":"1","depends":["python >=3","onedal"],"files":["lib/numpy.txt"]])
        try json("conda/envs/a/conda-meta/onedal-2.json",["name":"onedal","version":"2","depends":[],"files":["lib/libonedal_core.dylib"]])
        try f.write("conda/envs/a/lib/libonedal_core.dylib")
        try f.write("py/site-packages/Demo_Pkg-1.dist-info/METADATA",Data("Name: Demo_Pkg\nVersion: 1\nRequires-Dist: helper.lib (>=2)\nRequires-Dist: tests; extra == 'dev'\n\nRequires-Dist: body\n".utf8))
        try f.write("py/site-packages/Demo_Pkg-1.dist-info/RECORD",Data("demo/core.py,sha256=x,1\n".utf8))
        try f.write("py/site-packages/demo/core.py")
        try f.write("py/site-packages/helper_lib-3.dist-info/METADATA",Data("Name: helper-lib\nVersion: 3\n".utf8))
        try json("web/node_modules/left/package.json",["name":"left","version":"1","dependencies":["right":"^1"]])
        try json("web/node_modules/@org/right/package.json",["name":"right","version":"2"])
        try f.write("web/node_modules/@org/right/index.js")
        let t=try f.scan(),graph=try DependencyAnalyzer().index(t)
        XCTAssertEqual(graph.packages.count,8)
        func report(_ path:String)throws->DependencyReport{DependencyAnalyzer.inspect(t,try f.id(path,t),graph:graph)}
        XCTAssertEqual(try report("brew/Cellar/openssl@3/3.1/lib/libssl.txt").usedBy.map(\.source),["wget 1.2"])
        let onedal=try report("conda/envs/a/lib/libonedal_core.dylib")
        XCTAssertEqual(onedal.packages.map(\.name),["onedal"]);XCTAssertEqual(onedal.usedBy.map(\.source),["numpy 1"])
        let demo=try report("py/site-packages/demo/core.py")
        XCTAssertEqual(demo.packages.map(\.name),["Demo_Pkg"])
        XCTAssertEqual(demo.uses.map(\.target),["helper.lib"]);XCTAssertEqual(demo.uses.map(\.state),[.found])
        XCTAssertEqual(graph.packages.first{$0.name=="left"}?.requires,["right"])
        XCTAssertEqual(try report("web/node_modules/@org/right/index.js").packages.map(\.name),["right"])
    }
}
