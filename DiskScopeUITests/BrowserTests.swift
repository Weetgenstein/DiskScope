import XCTest
/// Synthetic input goes to whichever app is in front. Stop instead of pulling focus back from the user.
struct Interrupted:Error,CustomStringConvertible{
    let step:String
    var description:String{"DiskScope was not in front before \(step). Test stopped, nothing was sent to another app. Result unverified."}
}
@MainActor private func requireFront(_ app:XCUIApplication,_ step:String)throws{
    guard app.state == .runningForeground else{
        throw Interrupted(step:step)
    }
}
extension XCUIApplication{
    @MainActor func press(_ key:XCUIKeyboardKey,_ flags:XCUIElement.KeyModifierFlags=[])throws{
        try requireFront(self,"a key press");typeKey(key,modifierFlags:flags)
    }
    @MainActor func press(_ key:String,_ flags:XCUIElement.KeyModifierFlags=[])throws{
        try requireFront(self,"a key press");typeKey(key,modifierFlags:flags)
    }
    @MainActor func enter(_ text:String)throws{
        try requireFront(self,"typing");typeText(text)
    }
    @MainActor func press(on element:XCUIElement)throws{
        try requireFront(self,"a click");element.click()
    }
}
final class BrowserTests:XCTestCase{
    @MainActor func testBrowserAndInspector() throws{
        let app=XCUIApplication()
        defer{app.terminate()}
        app.launchArguments=["-ApplePersistenceIgnoreState","YES","--isolated","--ui-fixture","-AppleLanguages","(en)","-inspector","YES"]
        app.launch();app.activate()
        let first=app.tables.firstMatch
        guard first.waitForExistence(timeout:20) else{XCTFail("No table in main window");return}
        XCTAssertEqual(first.tableRows.count,2)
        try app.press(on:first.tableRows.element(boundBy:1))
        XCTAssertTrue(app.tables.element(boundBy:1).waitForExistence(timeout:3))
        try app.press(.rightArrow)
        XCTAssertTrue(app.descendants(matching:.any)["detailsPane"].waitForExistence(timeout:3))
        try app.press("i",[.command])
        XCTAssertTrue(app.descendants(matching:.any)["detailsPane"].waitForNonExistence(timeout:3))
        try app.press("i",[.command])
        try app.press("f",[.command])
        try app.enter("Readme")
        let query=app.searchFields["search"]
        XCTAssertEqual(query.value as? String,"Readme")
        let typed=XCTAttachment(screenshot:app.windows.firstMatch.screenshot());typed.name="Typed search";typed.lifetime = .keepAlways;add(typed)
        // Return commits the text when a Chinese input method is composing. With ABC it only resends the search.
        try app.press(.return)
        XCTAssertEqual(query.value as? String,"Readme")
        let result=app.tables.firstMatch.tableRows
        let predicate=NSPredicate(format:"count == 1")
        let expectation=XCTNSPredicateExpectation(predicate:predicate,object:result)
        _=XCTWaiter.wait(for:[expectation],timeout:3)
        if result.count != 1 { let dump=XCTAttachment(string:app.debugDescription);dump.lifetime = .keepAlways;add(dump) };XCTAssertEqual(result.count,1)
        XCTAssertTrue(app.tables.firstMatch.label.hasPrefix("Results"))
        try app.press("a",[.command])
        try app.press(.delete)
        let restored=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label BEGINSWITH 'Column'"),object:app.tables.firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for:[restored],timeout:3),.completed)
    }
}
