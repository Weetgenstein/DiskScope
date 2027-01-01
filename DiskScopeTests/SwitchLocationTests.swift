import SwiftUI
import XCTest
/// The whole window stays alive while its content is replaced, as when the user picks another location.
@MainActor final class SwitchLocationTests:XCTestCase{
    private func settle(_ host:NSView,_ what:String,_ done:()->Bool)async throws{
        let end=Date(timeIntervalSinceNow:15)
        while !done(){
            guard Date()<end else{XCTFail("Timed out: "+what);throw ScanFailure.cancelled}
            host.layoutSubtreeIfNeeded();try await Task.sleep(for:.milliseconds(5))
        }
        for _ in 0..<4{host.layoutSubtreeIfNeeded();try await Task.sleep(for:.milliseconds(10))}
    }
    func testAnotherLocationReplacesEveryPanel()async throws{
        let a=try Fixture(),b=try Fixture()
        try a.write("folder/inner/file",Data(count:90_000));try a.write("top",Data(count:5000))
        for k in 0..<30{try b.write("other/item \(k)",Data(count:2000))}
        let m=Workspace(isolated:true);defer{m.shutdown()}
        m.inspector=true
        let window=NSWindow(contentRect:CGRect(x:0,y:0,width:1200,height:760),styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        let host=NSHostingView(rootView:MainWindow(model:m).frame(width:1200,height:760))
        window.contentView=host;defer{window.contentView=nil;window.close()}
        var next=b
        m.scan(a.dir.path);try await settle(host,"first scan"){m.busy==nil && m.loaded}
        for panel in Panel.allCases{
            m.switchPanel(panel)
            if let id=m.tree.nodes.indices.last{m.select([id])}
            try await settle(host,"panel"){!m.filtering}
            m.scan(next.dir.path)
            // Lay out while the earlier result is gone and the new one has not arrived.
            host.layoutSubtreeIfNeeded();await Task.yield();host.layoutSubtreeIfNeeded()
            try await settle(host,"next scan from \(panel)"){m.busy==nil && m.loaded}
            XCTAssertNotNil(m.tree.nodes.first{$0.name==(next === b ? "other":"folder")})
            XCTAssertEqual(m.verification,.verified);XCTAssertEqual(m.selected,[])
            XCTAssertTrue(m.inspector,"Only the user closes the Inspector")
            next=next === b ? a:b
        }
    }
    func testNewLocationAfterCachedStart()async throws{
        let a=try Fixture(),b=try Fixture();try a.write("old/file");try b.write("new/file")
        let m=Workspace(isolated:true);defer{m.shutdown()}
        m.inspector=true;m.scanRoot=a.dir.path;m.publish(try a.scan(),state:.cached)
        let window=NSWindow(contentRect:CGRect(x:0,y:0,width:1200,height:760),styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        let host=NSHostingView(rootView:MainWindow(model:m).frame(width:1200,height:760))
        window.contentView=host;defer{window.contentView=nil;window.close()}
        try await settle(host,"cached"){true}
        m.scan(b.dir.path);host.layoutSubtreeIfNeeded()
        try await settle(host,"new scan"){m.busy==nil && m.loaded}
        XCTAssertTrue(m.inspector);XCTAssertNotNil(m.tree.lookup(m.tree.root+"/new/file"));XCTAssertEqual(m.verification,.verified)
    }
}
