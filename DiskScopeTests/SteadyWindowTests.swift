import SwiftUI
import XCTest
/// Renders the window off screen and compares areas while a scan reports its progress.
@MainActor final class SteadyWindowTests:XCTestCase{
    private static let size=CGSize(width:1200,height:760)
    private static let sidebar=CGRect(x:0,y:0,width:196,height:760),list=CGRect(x:200,y:0,width:690,height:730),inspector=CGRect(x:896,y:0,width:304,height:760),status=CGRect(x:200,y:734,width:690,height:26)
    private var window:NSWindow!,host:NSView!
    private func show(_ m:Workspace){
        window=NSWindow(contentRect:CGRect(origin:.zero,size:Self.size),styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        host=NSHostingView(rootView:MainWindow(model:m).frame(width:Self.size.width,height:Self.size.height));window.contentView=host
    }
    private func settle(_ done:()->Bool={true})async throws{
        let end=Date(timeIntervalSinceNow:15)
        while !done(){
            guard Date()<end else{XCTFail("Timed out");throw ScanFailure.cancelled}
            host.layoutSubtreeIfNeeded();try await Task.sleep(for:.milliseconds(10))
        }
        for _ in 0..<12{host.layoutSubtreeIfNeeded();try await Task.sleep(for:.milliseconds(25))}
    }
    private func picture()throws->NSBitmapImageRep{
        host.layoutSubtreeIfNeeded()
        let image=try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in:host.bounds));host.cacheDisplay(in:host.bounds,to:image);return image
    }
    /// Points in an area whose colour differs, and the rectangle around them.
    private func difference(_ a:NSBitmapImageRep,_ b:NSBitmapImageRep,_ area:CGRect)throws->(count:Int,box:CGRect){
        let p=try XCTUnwrap(a.bitmapData),q=try XCTUnwrap(b.bitmapData),scale=CGFloat(a.pixelsWide)/Self.size.width,bytes=a.bitsPerPixel/8
        XCTAssertEqual(a.bytesPerRow,b.bytesPerRow)
        var count=0,box=CGRect.null
        for y in Int(area.minY*scale)..<min(a.pixelsHigh,Int(area.maxY*scale)){for x in Int(area.minX*scale)..<min(a.pixelsWide,Int(area.maxX*scale)){
            let k=y*a.bytesPerRow+x*bytes
            if abs(Int(p[k])-Int(q[k]))>24 || abs(Int(p[k+1])-Int(q[k+1]))>24{count+=1;box=box.union(CGRect(x:CGFloat(x)/scale,y:CGFloat(y)/scale,width:1,height:1))}
        }}
        return (count,box)
    }
    private func sample()throws->Fixture{
        let f=try Fixture()
        for a in 0..<9{for b in 0..<4{try f.write("Folder \(a)/part \(b)",Data(count:3000*(a+1)+b*700))}}
        return f
    }
    func testOnlyTheCountersMoveDuringAFirstScan()async throws{
        let f=try sample(),m=Workspace(isolated:true);defer{m.shutdown();window.close()}
        m.inspector=true;show(m);m.scan(f.dir.path);try await settle{m.busy==nil && m.loaded}
        let before=try picture()
        // Another location, held in its first scan.
        m.events=nil;m.scan(f.url("Folder 1").path);m.token.cancel();m.generation+=1;let g=m.generation
        try await settle()
        let start=try picture();XCTAssertFalse(m.loaded)
        XCTAssertLessThan(try difference(before,start,Self.sidebar).count,20_000,"Only the highlight and the dimmed section change")
        var t=try f.scan()
        for k in 1...4{
            t.omitted=k*k*k*7919;t.elapsed=Double(k)*3.4;m.receive(t,g)
            for _ in 0..<3{
                try await Task.sleep(for:.milliseconds(50));let now=try picture()
                for (name,area) in [("sidebar",Self.sidebar),("inspector",Self.inspector),("status",CGRect(x:340,y:734,width:550,height:26))]{XCTAssertEqual(try difference(start,now,area).count,0,name)}
                let moved=try difference(start,now,Self.list).box
                XCTAssertTrue(moved.isNull || moved.height<70 && moved.width<320,"Only the spinner and the counters change: \(moved)")
            }
        }
    }
    func testARescanMovesNothing()async throws{
        let f=try sample(),m=Workspace(isolated:true);defer{m.shutdown();window.close()}
        m.inspector=true;show(m);m.scan(f.dir.path);try await settle{m.busy==nil && m.loaded}
        m.events=nil;let before=try picture(),version=m.tree.version
        m.rescan()
        var frames=0
        while !(m.busy==nil && m.tree.version != version) || frames<8{
            frames+=1;guard frames<400 else{XCTFail("Timed out");return}
            let now=try picture()
            for (name,area) in [("sidebar",Self.sidebar),("list",Self.list)]{
                let d=try difference(before,now,area);XCTAssertEqual(d.count,0,"\(name) in frame \(frames): \(d.box)")
            }
            // A button that needs a finished scan is dimmed meanwhile. Moved rows would cover a larger area.
            let rows=try difference(before,now,Self.inspector).box;XCTAssertTrue(rows.isNull || rows.height<30,"inspector in frame \(frames): \(rows)")
            // While work runs, only its name at the left changes. The time of the scan is replaced at the end.
            let bar=try difference(before,now,Self.status).box
            if m.busy != nil && m.tree.version==version{XCTAssertTrue(bar.isNull || bar.maxX<Self.status.minX+150,"status in frame \(frames): \(bar)")}
            try await Task.sleep(for:.milliseconds(5))
        }
    }
}
