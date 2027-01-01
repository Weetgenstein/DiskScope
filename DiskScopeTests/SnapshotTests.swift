import SwiftUI
import XCTest
/// Renders the window off screen. Writes images only when TEST_RUNNER_SNAPSHOTS names a folder.
@MainActor final class SnapshotTests:XCTestCase{
    private func settle(_ seconds:Double,_ done:()->Bool)async throws{
        let end=Date(timeIntervalSinceNow:seconds)
        while !done() && Date()<end{try await Task.sleep(for:.milliseconds(20))}
    }
    private func render(_ name:String,_ view:some View,_ size:CGSize,dark:Bool=false)async throws{
        let window=NSWindow(contentRect:CGRect(origin:.zero,size:size),styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        window.appearance=NSAppearance(named:dark ? .darkAqua:.aqua)
        let host=NSHostingView(rootView:view.frame(width:size.width,height:size.height).background(Color(nsColor:.windowBackgroundColor)))
        window.contentView=host;host.frame=CGRect(origin:.zero,size:size)
        for _ in 0..<12{host.layoutSubtreeIfNeeded();try await Task.sleep(for:.milliseconds(50))}
        let image=try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in:host.bounds))
        host.cacheDisplay(in:host.bounds,to:image)
        XCTAssertGreaterThan(image.pixelsWide,0)
        if let folder=ProcessInfo.processInfo.environment["SNAPSHOTS"]{
            try image.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:folder).appendingPathComponent(name+".png"))
        }
        window.contentView=nil;window.close()
    }
    func testEveryPanelRenders()async throws{
        let sample=try UITestFolder(rich:true),m=Workspace(isolated:true)
        defer{m.shutdown()}
        m.scan(sample.url.path)
        try await settle(20){m.busy==nil && m.verification == .verified}
        XCTAssertEqual(m.verification,.verified);m.events=nil
        m.analyzeApplications(leftovers:true);try await settle(20){m.analysis.running==nil}
        XCTAssertEqual(m.analysis.applications?.apps.count,2);XCTAssertGreaterThanOrEqual(m.analysis.leftovers?.count ?? 0,4)
        m.analyzeDuplicates();try await settle(20){m.analysis.running==nil}
        XCTAssertGreaterThanOrEqual(m.analysis.duplicates?.rows.count ?? 0,2)
        m.analyzeDependencies();try await settle(20){m.analysis.running==nil}
        XCTAssertEqual(m.analysis.graph?.broken.count,1)
        func content(_ m:Workspace)->some View{
            HStack(spacing:0){
                VStack(spacing:0){PathBar(model:m);Divider();PanelContent(model:m);Divider();StatusBar(model:m)}
                Divider();Inspector(model:m).frame(width:306)
            }
        }
        for dark in [false,true]{
            for panel in Panel.allCases{
                m.switchPanel(panel);try await settle(5){!m.filtering}
                try await render("\(panel.rawValue)-\(dark ? "dark":"light")",content(m),CGSize(width:1120,height:720),dark:dark)
            }
        }
        m.switchPanel(.columns)
        m.locate(path:m.tree.root+"/Library/Application Support/org.sample.editor/rootfs.img")
        try await render("inspector",Inspector(model:m),CGSize(width:306,height:1900))
        try await render("denied",DeniedView(model:m),CGSize(width:900,height:500))
        XCTAssertEqual(m.tree.nodes[m.focus].name,"rootfs.img")
        if let insight=m.selected.first.map({Insight.read(m.tree,$0,apps:m.analysis.applications,graph:m.analysis.graph,units:m.units)}){
            XCTAssertEqual(insight.owners.first?.bundleID,"org.sample.editor")
            try await render("ai",AISheet(model:m,id:m.focus,explanation:insight.explanation),CGSize(width:600,height:480))
            m.ai=AISettings(kind:.external,externalAddress:"https://ai.example.com/v1/chat/completions",externalModel:"demo-model")
            try await render("ai-external",AISheet(model:m,id:m.focus,explanation:insight.explanation),CGSize(width:600,height:500))
        }
    }
    func testIncompleteStatusInBothLanguages()async throws{
        let f=try Fixture();try f.write("Library/Containers/x",Data(count:70_000));try f.write("Library/data",Data(count:4_000_000))
        let locked=f.url("Library/Containers").path
        guard chmod(locked,0)==0 else{throw XCTSkip("Cannot restrict synthetic fixture")}
        defer{_ = chmod(locked,0o700)}
        let m=Workspace(isolated:true);defer{m.shutdown()}
        m.scan(f.dir.path);try await settle(10){m.busy==nil && m.loaded};XCTAssertEqual(m.verification,.incomplete);m.events=nil
        m.select([try XCTUnwrap(m.tree.lookup(f.url("Library").path))])
        let saved=UserDefaults.standard.string(forKey:"interfaceLanguage");defer{UserDefaults.standard.set(saved,forKey:"interfaceLanguage")}
        for language in ["en","zh-Hans"]{
            UserDefaults.standard.set(language,forKey:"interfaceLanguage")
            for width in [560.0,1000.0]{
                try await render("incomplete-\(language)-\(Int(width))",HStack(spacing:0){VStack(spacing:0){PanelContent(model:m);Divider();StatusBar(model:m)}.frame(width:width);Divider();Inspector(model:m).frame(width:306)},CGSize(width:width+307,height:420))
            }
            m.failed=true;m.warning="x";defer{m.failed=false;m.warning=nil}
            try await render("unavailable-\(language)",StatusBar(model:m).frame(width:700),CGSize(width:700,height:27))
        }
    }
}
