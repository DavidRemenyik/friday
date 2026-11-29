import XCTest

final class Walk: XCTestCase {
    func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? data.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOTS"]! + "/" + name + ".png"))
    }

    func testWalk() {
        let env = ProcessInfo.processInfo.environment
        let app = XCUIApplication()
        app.launchArguments = ["-idToken", env["TOKEN"]!, "-gatewayURL", env["GATEWAY"]!, "-contextURL", env["CONTEXT"]!]
        app.launch()

        let field = app.textFields["Ask Friday"].firstMatch.exists ? app.textFields["Ask Friday"].firstMatch : app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Give me the long version")
        shot("walk-01-typed")
        app.buttons["Send"].tap()
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 5))
        shot("walk-02-streaming")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Paragraph 30'")).firstMatch.waitForExistence(timeout: 40))
        XCTAssertTrue(app.buttons["Send"].waitForExistence(timeout: 10))
        shot("walk-03-long-done")
        app.swipeDown()
        app.swipeDown()
        XCTAssertTrue(app.buttons["Jump to latest"].waitForExistence(timeout: 5))
        shot("walk-04-scrolled-up")
        app.buttons["Jump to latest"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Paragraph 30'")).firstMatch.waitForExistence(timeout: 5))

        app.buttons["New chat"].tap()
        field.tap()
        field.typeText("What is on my Today list?")
        app.buttons["Send"].tap()
        XCTAssertTrue(app.staticTexts["Your day"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["Reading Today"].exists)
        shot("walk-05-today-reply")

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Give me the long version"].waitForExistence(timeout: 10))
        shot("walk-06-chat-list")
        app.staticTexts["Give me the long version"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Paragraph'")).firstMatch.waitForExistence(timeout: 10))
        shot("walk-07-reopened")

        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Context"].tap()
        XCTAssertTrue(app.staticTexts["Ship the iPhone app"].waitForExistence(timeout: 15))
        shot("walk-08-context-today")
        app.tabBars.buttons["Wiki"].tap()
        XCTAssertTrue(app.staticTexts["The Mac voice assistant Kristian builds."].waitForExistence(timeout: 15))
        app.staticTexts["The Mac voice assistant Kristian builds."].tap()
        XCTAssertTrue(app.staticTexts["Getting an iPhone app"].waitForExistence(timeout: 15))
        shot("walk-09-wiki-page")
        app.navigationBars.buttons["Wiki"].firstMatch.tap()
        app.tabBars.buttons["Memory"].tap()
        XCTAssertTrue(app.staticTexts["Kristian prefers the Zed editor"].waitForExistence(timeout: 15))
        let search = app.searchFields["Search memories"].firstMatch
        search.tap()
        search.typeText("Finn")
        XCTAssertTrue(app.staticTexts["Kristian lives on Finnøy"].waitForExistence(timeout: 15))
        shot("walk-10-memory-search")
        search.typeText("\n")
        let close = app.buttons.matching(NSPredicate(format: "label IN {'Close', 'Cancel', 'Lukk', 'Avbryt'}")).firstMatch
        if close.waitForExistence(timeout: 3) { close.tap() }
        app.tabBars.buttons["Days"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Worked on Friday'")).firstMatch.waitForExistence(timeout: 15))
        app.buttons["Yesterday"].tap()
        shot("walk-11-days-yesterday")
        app.tabBars.buttons["Profile"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'developer on Finnøy'")).firstMatch.waitForExistence(timeout: 15))
        shot("walk-12-profile")
    }
}
