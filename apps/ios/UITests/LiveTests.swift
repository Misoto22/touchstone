import XCTest

/// The whole way from a fresh start, against a service that runs and takes tasks. Skipped without `TEST_RUNNER_TOUCHSTONE_SERVER`, which
/// names one.
@MainActor
final class LiveTests: XCTestCase {
    func testConnectKeepSetATaskAndLeave() throws {
        continueAfterFailure = false
        let given = ProcessInfo.processInfo.environment
        guard let server = given["TOUCHSTONE_SERVER"] else { throw XCTSkip("no service is named") }
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_AU"]
        app.launch()
        let address = app.textFields.firstMatch, settings = app.buttons["Settings"]
        if settings.waitForExistence(timeout: 3) { leave(app) }
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        address.typeText(server)
        XCTAssertTrue(app.buttons["Connect"].isHittable, "the keyboard is over the button")
        app.buttons["Connect"].tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 40))

        // What was read is there at once at the next start.
        XCUIDevice.shared.press(.home)
        app.terminate()
        app.launch()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["Loading"].firstMatch.exists)

        app.buttons["New"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Task'")).firstMatch.tap()
        let text = given["TOUCHSTONE_TASK"] ?? "Say in the README what this is for"
        let field = app.textViews.firstMatch.waitForExistence(timeout: 5) ? app.textViews.firstMatch : app.textFields.firstMatch
        field.typeText(text)
        app.buttons["Set the task"].tap()
        XCTAssertTrue(app.buttons["Set the task"].waitForNonExistence(timeout: 20))
        app.buttons["Agents"].firstMatch.tap()
        let queued = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", String(text.prefix(20)))).firstMatch
        XCTAssertTrue(queued.waitForExistence(timeout: 20), "the task is not queued")
        if given["TOUCHSTONE_TASK"] == nil { app.buttons["Take back"].firstMatch.tap() }
        app.buttons["Projects"].firstMatch.tap()
        if given["TOUCHSTONE_STAY"] == nil { leave(app) }
    }

    private func leave(_ app: XCUIApplication) {
        app.buttons["Settings"].tap()
        app.swipeUp()
        app.buttons["Disconnect"].firstMatch.tap()
        app.buttons.matching(identifier: "Disconnect").allElementsBoundByIndex.last?.tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 10))
    }
}
