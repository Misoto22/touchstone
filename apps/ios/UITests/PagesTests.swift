import XCTest

/// Walks through the app on made-up data, as a person does.
@MainActor
final class PagesTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws { continueAfterFailure = false }

    private func open(_ arguments: String...) { launch(arguments) }

    private func launch(_ arguments: [String]) {
        app.launchArguments = ["-fixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_AU"] + arguments
        app.launch()
    }

    private func see(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let found = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 10), "\(text) is not shown", file: file, line: line)
    }

    private func tap(_ beginning: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", beginning)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "\(beginning) is not there", file: file, line: line)
        button.tap()
    }

    func testWhatCloudflareCostsAndWhoUsesIt() {
        open("-tab", "ops", "-cloudflare")
        see("About $18.90")
        see("Needs you")
        tap("Costs")
        tap("Workers CPU")
        see("lantern-web")
        app.navigationBars.buttons.firstMatch.tap()
        see("Within the plan")
    }

    func testSkillsAndServersAreSharedOnlyAfterALook() {
        open("-kit")
        see("Connectors of Claude")
        app.staticTexts["Mail"].firstMatch.tap()
        see("Skills it brings")
        see("find-a-thread")
        see("Give it to Codex too")
        tap("Close")
        tap("Skills")
        tap("Look at them")
        see("The folders of now are moved")
        see("Share 5")
        app.switches["translate"].firstMatch.tap()
        see("Share 4")
        tap("Cancel")
        app.staticTexts["release-notes"].firstMatch.tap()
        see("Another version")
        tap("Use the shared one")
        see("What is there now is kept in a copy.")
    }

    func testAnEarlierVersionRunsAgainOnlyAfterAQuestion() {
        open("-tab", "ops", "-cloudflare-worker", "w4")
        see("harbour-api")
        // The row is read as one, and its button stands at the end of it.
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Version 51")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        if row.frame.maxY > app.frame.height - 120 { app.swipeUp() }
        row.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -18, dy: 0)).tap()
        see("Let version 51 of harbour-api (Production) run again?")
    }

    func testTheTabsAreThereAgainOnTheWayBackFromASession() {
        open("-tab", "sessions")
        tap("cart between visits")
        XCTAssertTrue(app.tabBars.firstMatch.waitForNonExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 2))
    }

    /// A long one opens at its end and reads back only as far as somebody goes, and the arrow leads to the end again.
    func testALongSessionStaysWhereItIsLeft() {
        open("-tab", "sessions", "-session", "s1", "-endless")
        let arrow = app.buttons["To the end"], page = app.scrollViews.firstMatch
        XCTAssertTrue(app.buttons["Reply"].exists || page.waitForExistence(timeout: 10))
        XCTAssertFalse(arrow.waitForExistence(timeout: 4), "it opens at its end")
        for _ in 0..<12 where !arrow.exists || page.frame.minY > 0 { page.swipeDown(velocity: .fast) }
        XCTAssertTrue(arrow.waitForExistence(timeout: 2))
        sleep(4)
        // Not how many texts there are: the session works on meanwhile, and the arrow counts what is new.
        func first() -> String { let text = page.staticTexts.firstMatch; return "\(text.label) at \(Int(text.frame.minY))" }
        let before = first()
        sleep(4)
        XCTAssertEqual(first(), before, "it goes on reading by itself")
        arrow.tap()
        XCTAssertTrue(arrow.waitForNonExistence(timeout: 4), "the arrow leads nowhere")
        sleep(3)
        XCTAssertFalse(arrow.exists, "it does not stay at the end")
    }

    func testTheSettingsSayWhatKeepsTheComputerThere() {
        open("-settings")
        tap("Always reachable")
        see("Docker starts by itself")
        see("brew services start colima")
        see("FileVault needs your password")
    }

    func testFromAProjectToAnAgentAndBack() {
        open()
        see("3 projects need you.")
        tap("lantern")
        see("Built with")
        app.buttons["switch.Dev"].tap()
        tap("Docs")
        see("Looks for")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["switch.Ops"].tap()
        see("From commit to people")
        see("Staging")
    }

    func testATileLeadsToWhatIsBehindIt() {
        open("-project", "lantern", "-part", "ops")
        app.swipeUp()
        tap("Security")
        see("pillow")
    }

    func testATaskIsWrittenAndSent() {
        open("-project", "lantern")
        tap("New")
        tap("Task")
        let send = app.buttons["Set the task"]
        XCTAssertTrue(send.waitForExistence(timeout: 10))
        XCTAssertFalse(send.isEnabled)
        app.textViews.firstMatch.exists ? app.textViews.firstMatch.typeText("Add a button") : app.textFields.firstMatch.typeText("Add a button")
        XCTAssertTrue(send.isEnabled)
        send.tap()
        XCTAssertTrue(send.waitForNonExistence(timeout: 10))
    }

    func testFromAMachineListToOneOfThem() {
        open("-tab", "machines")
        tap("Studio")
        see("CPU heat")
        tap("In use")
        see("Over time")
        app.buttons["switch.Updates"].tap()
        see("ripgrep")
    }

    func testASimulatorIsTouchedAndRuled() {
        open("-tab", "machines", "-simulator", "SIM-PHONE")
        see("The screen of iPhone 18 Pro")
        tap("Home")
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2))
        // A finger that goes sideways on the screen goes sideways there, and not to the next page here.
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "The screen of iPhone 18 Pro")).firstMatch.swipeLeft()
        XCTAssertTrue(app.buttons["switch.Screen"].isSelected)
        tap("Full screen")
        let handle = app.buttons["Show the controls"]
        XCTAssertTrue(handle.waitForExistence(timeout: 10), "the bar does not go away")
        handle.tap()
        tap("Close")
        XCTAssertTrue(app.buttons["Full screen"].waitForExistence(timeout: 10))
    }

    func testPagesUnderASwitchAreSwiped() {
        open("-tab", "agents", "-history")
        XCTAssertTrue(app.buttons["switch.All"].waitForExistence(timeout: 10))
        for next in ["switch.Pull requests", "switch.Trouble"] {
            app.swipeLeft()
            XCTAssertTrue(app.buttons[next].wait(for: \.isSelected, toEqual: true, timeout: 5), "\(next) was not reached")
        }
        app.buttons["switch.All"].tap()
        see("Nothing to fix")
    }

    func testAProviderSaysHowItIsOnEachMachine() {
        open("-settings")
        tap("Providers")
        see("Workshop")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'this machine'")).firstMatch.exists)
    }

    func testAListLeadsToAPageWithAllOfIt() {
        open("-tab", "agents")
        tap("Show all")
        see("Lantern")
        app.navigationBars.buttons.firstMatch.tap()
        tap("History")
        see("Yesterday")
    }

    func testAnAppIsBuiltOnASimulator() {
        open("-build")
        tap("lantern/ios")
        see("iPhone 18 Pro")
        let build = app.buttons["Build"]
        XCTAssertTrue(build.isEnabled)
        build.tap()
        XCTAssertTrue(build.waitForNonExistence(timeout: 10))
    }

    func testAProjectInTheGraphShowsWhoUsesIt() {
        open("-dependencies")
        tap("toolkit")
        see("Used by")
    }

    func testSearchFindsAPullRequest() {
        open("-search")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("by its maker")
        see("Find a lantern by its maker")
    }

    /// Contrast is left to the eye: the audit measures it on glass and on pictures, where it finds what nobody sees.
    private func audit(_ pages: [[String]]) throws {
        for page in pages {
            launch(page)
            XCTAssertTrue(app.staticTexts.firstMatch.waitForExistence(timeout: 10))
            try app.performAccessibilityAudit(for: [.sufficientElementDescription, .hitRegion, .trait, .elementDetection]) { issue in
                // Without an element it is about the keyboard, which is the system's. And a file is called what it is called.
                issue.element.map { $0.label.hasSuffix(".swift") } ?? true
            }
        }
    }

    func testProjectsCanBeUsedByEverybody() throws {
        try audit([
            [], ["-project", "lantern"], ["-project", "lantern", "-part", "dev"], ["-project", "lantern", "-part", "ops"],
            ["-project", "lantern", "-agent", "audit"], ["-dependencies"], ["-shelves"], ["-settings"], ["-task"], ["-new"],
        ])
    }

    func testAgentsAndOpsCanBeUsedByEverybody() throws {
        try audit([
            ["-tab", "agents"], ["-tab", "agents", "-models"], ["-tab", "agents", "-staff", "example/harbour"], ["-tab", "agents", "-usage"],
            ["-tab", "agents", "-run", "a1"], ["-tab", "ops"], ["-tab", "ops", "-topic", "security"], ["-tab", "ops", "-topic", "packages"],
            ["-tab", "ops", "-topic", "releases"],
        ])
    }

    func testMachinesCanBeUsedByEverybody() throws {
        try audit([
            ["-tab", "machines"], ["-tab", "machines", "-machine", "studio"], ["-tab", "machines", "-simulators"],
            ["-tab", "machines", "-simulator", "SIM-PHONE"], ["-tab", "machines", "-apps"], ["-build"], ["-create"], ["-search"],
        ])
    }

    func testWordsAppearWhileTheyAreSaid() {
        launch(["-tab", "sessions", "-session", "s1"])
        XCTAssertTrue(app.buttons["speak"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["speak"].firstMatch.tap()
        let heard = app.descendants(matching: .any)["heard"].firstMatch
        XCTAssertTrue(heard.waitForExistence(timeout: 3))
        expectation(for: NSPredicate(format: "label CONTAINS '然后把测试也跑一遍'"), evaluatedWith: heard)
        waitForExpectations(timeout: 10)
        app.buttons["pause"].firstMatch.tap()
        // It is text like any other now.
        let field = app.descendants(matching: .any)["composer"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertTrue((field.value as? String)?.contains("payment answers late") == true)
    }

    func testACommandAndAFileArePutInWithATap() {
        launch(["-tab", "sessions", "-session", "s1"])
        let field = app.descendants(matching: .any)["composer"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("/comp")
        let command = app.buttons.matching(NSPredicate(format: "label CONTAINS '/compact'")).firstMatch
        XCTAssertTrue(command.waitForExistence(timeout: 5))
        command.tap()
        XCTAssertEqual(field.value as? String, "/compact ")
        field.typeText("@Cart.t")
        let file = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Cart.tsx'")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 5))
        file.tap()
        XCTAssertEqual(field.value as? String, "/compact @src/cart/Cart.tsx ")
        // What is not sent is there again after the page was left.
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'cart between visits'")).firstMatch.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "/compact @src/cart/Cart.tsx ")
    }

    func testAFingerThatRestsOnATabOpensWhatIsBehindIt() {
        launch(["-tab", "ops"])
        XCTAssertTrue(app.tabBars.buttons["Sessions"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Sessions"].press(forDuration: 0.8)
        let begin = app.buttons["New session"].firstMatch
        XCTAssertTrue(begin.waitForExistence(timeout: 3))
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'cart between visits'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["speak"].firstMatch.waitForExistence(timeout: 5))
    }

    func testTheLookIsChosenInTheSettings() {
        launch(["-settings"])
        app.buttons["Appearance"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Dark"].firstMatch.waitForExistence(timeout: 3))
        app.buttons["Dark"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Dark"].firstMatch.isSelected)
        app.buttons["System"].firstMatch.tap()
        XCTAssertTrue(app.buttons["System"].firstMatch.isSelected)
    }

    func testTheMenuOfASessionShowsWhatGoesOnBehindIt() {
        open("-tab", "sessions", "-session", "s1")
        app.buttons["session menu"].tap()
        for name in ["Pin", "Rename", "Share", "Archive"] { see(name) }
        tap("Activity")
        see("Run every test of the shop")
        see("store.ts")
    }

    func testASessionIsGivenChromeAndLosesItAgain() {
        open("-tab", "sessions", "-session", "s1")
        app.buttons["attach"].tap()
        app.buttons["Chrome"].tap()
        tap("Without Chrome")
        XCTAssertTrue(app.buttons["Without Chrome"].waitForNonExistence(timeout: 5))
    }

    func testAMachineIsUsedFromHere() {
        open("-tab", "machines", "-machine", "studio")
        tap("Terminal")
        XCTAssertTrue(app.descendants(matching: .any)["terminal"].firstMatch.waitForExistence(timeout: 10))
        tap("ctrl")
        XCTAssertTrue(app.buttons["ctrl"].isSelected)
        tap("Close")
        tap("Screen")
        XCTAssertTrue(app.descendants(matching: .any)["mac screen"].firstMatch.waitForExistence(timeout: 10))
        tap("Write")
        see("esc")
        tap("Close")
        see("Terminal")
    }

    func testAScreenAndATerminalLieOnTheirSide() {
        for (page, what) in [("-screen", "mac screen"), ("-terminal", "terminal")] {
            open(page, "studio")
            let shown = app.descendants(matching: .any)[what].firstMatch
            XCTAssertTrue(shown.waitForExistence(timeout: 10))
            tap("Turn")
            let window = app.windows.firstMatch
            expectation(for: NSPredicate { _, _ in MainActor.assumeIsolated { window.frame.width > window.frame.height && shown.frame.height > 60 } }, evaluatedWith: nil)
            waitForExpectations(timeout: 10)
            if page == "-screen" {
                // The keyboard takes the room, and gives it back.
                tap("Write")
                see("esc")
                tap("Write")
            }
            tap("Close")
            expectation(for: NSPredicate { _, _ in MainActor.assumeIsolated { window.frame.width < window.frame.height } }, evaluatedWith: nil)
            waitForExpectations(timeout: 10)
        }
    }

    func testWhatHasToBeAllowedAtTheComputerIsSaid() {
        open("-screen", "studio", "-asks")
        see("Allow it once on the computer")
        see("Accessibility")
    }

    func testAWebsiteIsLookedAtInThreeWays() {
        open("-tab", "ops", "-website", "lantern.example")
        see("Found in search results")
        tap("AEO")
        see("Used in Google's AI answers")
        tap("GEO")
        see("llms.txt")
    }

    func testAProjectGetsAnotherIcon() {
        launch(["-tab", "projects"])
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'lantern'")).firstMatch.tap()
        let icon = app.buttons["change icon"].firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 5))
        icon.tap()
        tap("Picture")
        XCTAssertTrue(app.buttons["Photos"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Files"].firstMatch.isHittable)
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.lifetime = .keepAlways
        add(picture)
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(icon.waitForExistence(timeout: 3))
    }

    func testASessionIsArchivedWithASwipe() throws {
        guard #available(iOS 27, *) else { throw XCTSkip("Rows outside a List are swiped from iOS 27 on") }
        app.launchArguments = ["-fixture", "-AppleLanguages", "(en)", "-tab", "sessions"]
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'importer after'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).press(forDuration: 0.05, thenDragTo: row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        XCTAssertTrue(app.buttons["Archive"].firstMatch.waitForExistence(timeout: 3))
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.lifetime = .keepAlways
        add(picture)
    }
}
