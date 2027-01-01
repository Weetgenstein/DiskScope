import XCTest
final class VisualizationTests:XCTestCase{
    func testSquarifiedAreas(){
        // The example of the original paper.
        let area=CGRect(x:10,y:5,width:600,height:400),values=[6.0,6,4,3,2,2,1],r=TreemapLayout.squarify(values,in:area)
        XCTAssertEqual(r.count,7)
        for (i,box) in r.enumerated(){
            XCTAssertEqual(Double(box.width*box.height),values[i]*10000,accuracy:1)
            XCTAssertTrue(area.insetBy(dx:-0.01,dy:-0.01).contains(box))
            XCTAssertLessThan(max(box.width/box.height,box.height/box.width),3)
            for other in r[(i+1)...]{let x=box.intersection(other);XCTAssertLessThan(x.isNull ? 0:x.width*x.height,0.5)}
        }
        XCTAssertEqual(r[0].width,300,accuracy:0.1);XCTAssertEqual(r[0].height,200,accuracy:0.1)
        XCTAssertEqual(TreemapLayout.squarify([0,0],in:area).count,2);XCTAssertEqual(TreemapLayout.squarify([1],in:.zero),[.zero])
    }
    private func sample()throws->(Fixture,Tree){
        let f=try Fixture()
        try f.write("big/one",Data(count:400_000));try f.write("big/two",Data(count:200_000))
        try f.write("mid",Data(count:300_000))
        for i in 0..<500{try f.write("many/f\(i)",Data(count:10))}
        try f.write(".hidden",Data(count:100_000))
        return (f,try f.scan())
    }
    func testMapsCoverTheFolder()throws{
        let (f,t)=try sample(),source=MapSource(tree:t,metric:.logical,hidden:false)
        let total=source.children(0).reduce(0){$0+$1.bytes}
        let area=CGRect(x:0,y:0,width:800,height:600),boxes=TreemapLayout.shapes(source,folder:0,area:area)
        let top=boxes.filter{$0.depth==0}
        XCTAssertEqual(top.reduce(0){$0+$1.bytes},total)
        XCTAssertEqual(top.reduce(0.0){$0+Double($1.rect.width*$1.rect.height)},480_000,accuracy:10)
        XCTAssertFalse(boxes.contains{$0.id==t.lookup(f.url(".hidden").path)})
        // Nested items stay inside their folder.
        let big=try f.id("big",t),outer=try XCTUnwrap(boxes.first{$0.id==big})
        XCTAssertTrue(outer.container)
        for child in boxes where child.folder==big{XCTAssertTrue(outer.rect.contains(child.rect))}
        let arcs=SunburstLayout.shapes(source,folder:0),ring=arcs.filter{$0.depth==0}
        var angle=0.0
        for s in ring{guard case .arc(let a,let b,_)=s.form else{return XCTFail()};XCTAssertEqual(a,angle,accuracy:0.001);XCTAssertEqual((b-a)/(2 * .pi),Double(s.bytes)/Double(total),accuracy:0.001);angle=b}
        XCTAssertEqual(angle,2 * .pi,accuracy:0.03)
        XCTAssertEqual(SunburstLayout.hit(arcs,angle:0.1,ring:0),0);XCTAssertNil(SunburstLayout.hit(arcs,angle:0.1,ring:9))
        // Small items are combined instead of dropped.
        let many=SunburstLayout.shapes(source,folder:try f.id("many",t))
        XCTAssertEqual(many.first{$0.id==nil}?.combined,500)
    }
    func testLargeFolderLayoutIsFast()throws{
        var t=Tree(root:"/big"),info=DSInfo();info.mode=UInt16(S_IFDIR);info.ino=1
        _=t.add(Item(name:"big",info:info,parent:-1));info.mode=UInt16(S_IFREG)
        for i in 0..<100_000{info.ino=UInt64(i+2);info.size=Int64(i*7919%1_000_003);info.disk=info.size;_=t.add(Item(name:"f\(i)",info:info,parent:0))}
        t.aggregate()
        let start=ProcessInfo.processInfo.systemUptime
        let boxes=TreemapLayout.shapes(MapSource(tree:t,metric:.allocated,hidden:true),folder:0,area:CGRect(x:0,y:0,width:1200,height:800))
        let seconds=ProcessInfo.processInfo.systemUptime-start
        print("treemap layout 100000 items seconds",seconds)
        XCTAssertLessThanOrEqual(boxes.count,2001);XCTAssertLessThan(seconds,1.5)
    }
}
