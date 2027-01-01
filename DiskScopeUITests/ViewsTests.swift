import XCTest
/// Walks through every view on generated sample data. Like BrowserTests, it stops if another app comes to the front.
final class ViewsTests:XCTestCase{
    /// Later steps depend on earlier ones. Continuing after a failure would report unrelated problems.
    override func setUp(){continueAfterFailure=false}
    @MainActor private func start(_ extra:[String]=[])->XCUIApplication{
        let app=XCUIApplication()
        app.launchArguments=["-ApplePersistenceIgnoreState","YES","--isolated","--ui-fixture","-AppleLanguages","(en)","-inspector","YES"]+extra
        app.launch();app.activate();return app
    }
    @MainActor private func shot(_ app:XCUIApplication,_ name:String){
        let image=XCTAttachment(screenshot:app.windows.firstMatch.screenshot());image.name=name;image.lifetime = .keepAlways;add(image)
    }
    @MainActor private func until(_ seconds:Double,_ done:()->Bool)->Bool{
        let end=Date(timeIntervalSinceNow:seconds)
        while !done(){if Date()>end{return false};RunLoop.current.run(until:Date(timeIntervalSinceNow:0.1))}
        return true
    }
    @MainActor private func any(_ app:XCUIApplication,_ id:String)->XCUIElement{app.descendants(matching:.any)[id].firstMatch}
    @MainActor private func row(_ app:XCUIApplication,_ name:String)->XCUIElement{
        app.tables.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@",name+", ")).firstMatch
    }
    @MainActor func testFourViewsAndShortcuts()throws{
        let app=start(["--rich"]);defer{app.terminate()}
        XCTAssertTrue(row(app,"Library").waitForExistence(timeout:20))
        XCTAssertTrue(until(10){self.any(app,"state").label=="Verified" || self.any(app,"state").value as? String=="Verified"})
        try app.press(on:row(app,"Library"))
        XCTAssertTrue(until(4){self.any(app,"inspectorPath").value.map{"\($0)".hasSuffix("/Library")} ?? false});shot(app,"Columns")
        // Treemap follows the selection, and Left returns to the folder above.
        try app.press("2",[.command])
        let map=any(app,"mapCanvas");XCTAssertTrue(map.waitForExistence(timeout:4))
        XCTAssertTrue(until(4){self.any(app,"mapUp").isEnabled});shot(app,"Treemap")
        try app.press(on:any(app,"zoomIn"))
        try app.press(on:any(app,"mapUp"));XCTAssertTrue(until(4){!self.any(app,"mapUp").isEnabled})
        try app.press("3",[.command]);XCTAssertTrue(until(4){map.label=="Sunburst"});shot(app,"Sunburst")
        try app.press(on:any(app,"applications"))
        let analyze=app.buttons["analyze"].firstMatch;XCTAssertTrue(analyze.waitForExistence(timeout:4))
        try app.press(on:analyze)
        XCTAssertTrue(app.staticTexts["Sample Editor"].firstMatch.waitForExistence(timeout:20));shot(app,"Applications")
        try app.press("1",[.command]);XCTAssertTrue(until(4){app.tables.firstMatch.label.hasPrefix("Column")})
        for name in ["large","duplicates","leftovers","caches","dependencies","issues"]{
            try app.press(on:any(app,name))
            if ["duplicates","dependencies"].contains(name){
                XCTAssertTrue(analyze.waitForExistence(timeout:4));try app.press(on:analyze)
                _=until(15){app.buttons["Refresh"].exists}
            }
            shot(app,name)
        }
        try app.press("[",[.command]);XCTAssertTrue(until(4){app.state == .runningForeground})
    }
    @MainActor func testKeyboardMenuAndQuickLook()throws{
        let app=start();defer{app.terminate()}
        XCTAssertTrue(row(app,"Shelf").waitForExistence(timeout:20))
        let path=any(app,"inspectorPath")
        func selected(_ end:String)->Bool{until(4){path.value.map{"\($0)".hasSuffix(end)} ?? false}}
        try app.press(on:row(app,"Shelf"));XCTAssertTrue(selected("/Shelf"))
        try app.press(.rightArrow);XCTAssertTrue(selected("/Shelf/Readme.txt"))
        // Space opens the system preview panel and closes it again.
        let before=app.windows.count+app.dialogs.count
        try app.press(.space);XCTAssertTrue(until(6){app.windows.count+app.dialogs.count>before},"Quick Look did not open")
        try app.press(.space);XCTAssertTrue(until(6){app.windows.count+app.dialogs.count==before},"Quick Look did not close")
        try app.press(.leftArrow);XCTAssertTrue(selected("/Shelf"))
        try app.press(.upArrow);XCTAssertTrue(selected("/Second.dat"))
        try app.press(.downArrow);XCTAssertTrue(selected("/Shelf"))
        // The menu holds every action of the specification. Escape closes it without running one.
        guard app.state == .runningForeground else{throw Interrupted(step:"the context menu")}
        // A text file always has an app that can open it.
        row(app,"Readme.txt").rightClick()
        for name in ["Open","Open With","Quick Look","Reveal in Finder","Copy","Copy Path","Get Info","Explain This File","Analyze Dependencies","Find Duplicates","Rescan","Move to Trash…"]{
            XCTAssertTrue(app.menuItems[name].firstMatch.waitForExistence(timeout:3),name)
        }
        try app.press(.escape)
        // Moving to the Trash always asks first. The test cancels.
        try app.press(.delete,[.command])
        let cancel=app.buttons["Cancel"].firstMatch;XCTAssertTrue(cancel.waitForExistence(timeout:6));shot(app,"Trash review")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"value CONTAINS 'Readme.txt' OR label CONTAINS 'Readme.txt'")).firstMatch.exists)
        try app.press(on:cancel);XCTAssertTrue(until(4){!cancel.exists});XCTAssertTrue(row(app,"Readme.txt").exists)
        try app.press("r",[.command]);XCTAssertTrue(until(8){self.row(app,"Second.dat").exists})
    }
}
