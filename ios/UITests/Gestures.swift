import XCTest

final class Gestures: XCTestCase {
    private func launch(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sampleScreen", screen]
        app.launch()
        return app
    }

    private func drag(_ app: XCUIApplication, from start: XCUICoordinate, dx: CGFloat, dy: CGFloat) {
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: dx, dy: dy)))
    }

    private func drawerOpen(_ app: XCUIApplication) -> Bool {
        let frame = app.staticTexts["Context"].firstMatch.frame
        return frame.minX >= 0 && frame.maxX <= app.frame.maxX
    }

    func testSwipeRightFromTheMiddleOpensHistory() {
        let app = launch("empty")
        XCTAssertTrue(app.staticTexts["What can I help with?"].waitForExistence(timeout: 10))
        XCTAssertFalse(drawerOpen(app))
        drag(app, from: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)), dx: 220, dy: 0)
        let opened = expectation(for: NSPredicate { _, _ in self.drawerOpen(app) }, evaluatedWith: nil)
        wait(for: [opened], timeout: 3)
        drag(app, from: app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)), dx: -220, dy: 0)
        let closed = expectation(for: NSPredicate { _, _ in !self.drawerOpen(app) }, evaluatedWith: nil)
        wait(for: [closed], timeout: 3)
    }

    func testSwipeOnWideCodeScrollsInsteadOfOpeningHistory() {
        let app = launch("table-code")
        let code = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'struct TurnStream'")).firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        drag(app, from: code.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)), dx: 200, dy: 0)
        let opened = expectation(for: NSPredicate { _, _ in self.drawerOpen(app) }, evaluatedWith: nil)
        opened.isInverted = true
        wait(for: [opened], timeout: 1.5)
    }

    func testSwipeDownHidesTheKeyboard() {
        let app = launch("empty")
        let field = app.textFields["Ask Friday"].firstMatch.exists ? app.textFields["Ask Friday"].firstMatch : app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        drag(app, from: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)), dx: 0, dy: 200)
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.keyboards.firstMatch)
        wait(for: [gone], timeout: 5)
    }

    func testSwipeUpAtTheBottomOpensTheKeyboard() {
        let app = launch("empty")
        XCTAssertTrue(app.staticTexts["What can I help with?"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        drag(app, from: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.86)), dx: 0, dy: -220)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
    }
}
