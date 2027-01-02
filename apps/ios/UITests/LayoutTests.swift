import XCTest

/// Looks at how the pages are built: none goes on for ever, all stands on the same few lines, and the end of each can be read.
@MainActor
final class LayoutTests: XCTestCase {
    private let app = XCUIApplication()
    private static let margin = 16.0

    override func setUp() async throws { continueAfterFailure = true }

    private static let pages: [String: [String]] = [
        "projects": [], "overview": ["-project", "lantern"], "project dev": ["-project", "lantern", "-part", "dev"],
        "project ops": ["-project", "lantern", "-part", "ops"], "agent": ["-project", "lantern", "-agent", "audit"],
        "issues": ["-project", "lantern", "-list", "issues"], "pulls": ["-project", "lantern", "-list", "pulls"],
        "changes": ["-project", "lantern", "-list", "changes"], "project releases": ["-project", "lantern", "-list", "releases"],
        "components": ["-project", "lantern", "-list", "parts"], "project dependencies": ["-project", "lantern", "-list", "dependencies"],
        "project ci": ["-project", "lantern", "-topic", "checks"], "project security": ["-project", "lantern", "-topic", "security"],
        "dependencies": ["-dependencies"], "shelves": ["-shelves"],
        "agents": ["-tab", "agents"], "history": ["-tab", "agents", "-history"], "results": ["-tab", "agents", "-results"],
        "models": ["-tab", "agents", "-models"], "staff": ["-tab", "agents", "-staff", "example/harbour"], "usage": ["-tab", "agents", "-usage"],
        "run": ["-tab", "agents", "-run", "a1"], "ops": ["-tab", "ops"], "ci": ["-tab", "ops", "-topic", "checks"],
        "security": ["-tab", "ops", "-topic", "security"], "packages": ["-tab", "ops", "-topic", "packages"], "releases": ["-tab", "ops", "-topic", "releases"],
        "app releases": ["-tab", "ops", "-releases"], "app release": ["-tab", "ops", "-release", "example.lantern"], "websites": ["-tab", "ops", "-websites"],
        "cloudflare": ["-tab", "ops", "-cloudflare"], "cloudflare meter": ["-tab", "ops", "-meter", "workers-cpu"],
        "cloudflare worker": ["-tab", "ops", "-cloudflare-worker", "w4"], "cloudflare site": ["-tab", "ops", "-cloudflare-site", "z2"],
        "website": ["-tab", "ops", "-website", "lantern.example"], "deployments": ["-tab", "ops", "-deployments"], "runners": ["-tab", "ops", "-runners"],
        "conventions": ["-conventions"], "session": ["-tab", "sessions", "-session", "s1"], "steward": ["-steward", "lantern"], "sessions": ["-tab", "sessions"],
        "machines": ["-tab", "machines"], "machine": ["-tab", "machines", "-machine", "studio"],
        "machine processes": ["-tab", "machines", "-machine", "studio", "-part", "processes"],
        "machine updates": ["-tab", "machines", "-machine", "studio", "-part", "updates"], "machine tools": ["-tab", "machines", "-machine", "studio", "-part", "tools"],
        "machine programs": ["-tab", "machines", "-machine", "studio", "-part", "programs"],
        "simulators": ["-tab", "machines", "-simulators"], "simulator": ["-tab", "machines", "-simulator", "SIM-PHONE"], "apps": ["-tab", "machines", "-apps"],
    ]

    private func open(_ page: [String], _ more: String...) {
        app.launchArguments = ["-fixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_AU"] + page + more
        app.launch()
        XCTAssertTrue(app.scrollViews.firstMatch.waitForExistence(timeout: 10))
    }

    /// Longer than two screens for a reason: a simulator is as tall as the screen by itself, and its buttons stand below.
    private static let taller = ["simulator": 2.2]

    /// Two screens at most, but for a conversation, which is as long as it is. One that is longer holds more than one subject, or too many rows of it.
    func testNoPageIsLongerThanTwoScreens() {
        var report: [(Double, String)] = []
        for (name, page) in Self.pages.sorted(by: { $0.key < $1.key }) where name != "session" {
            open(page, "-measure")
            _ = app.staticTexts["height"].firstMatch.waitForExistence(timeout: 10)
            sleep(2)
            let inSight = app.staticTexts.matching(identifier: "height").allElementsBoundByIndex.last { $0.frame.minX > -1 && $0.frame.minX < app.frame.width - 1 }
            let sizes = (inSight?.label ?? "").split(separator: " ").compactMap { Double($0) }
            guard sizes.count == 2 else { XCTFail("\(name) does not say how tall it is"); continue }
            let screens = sizes[0] / sizes[1]
            report.append((screens, name))
            XCTAssertLessThanOrEqual(screens, Self.taller[name] ?? 2, "\(name) is \(screens) screens long")
        }
        print("HEIGHTS\n" + report.sorted { $0.0 > $1.0 }.map { "\($0.0.formatted(.number.precision(.fractionLength(2)))) \($0.1)" }.joined(separator: "\n"))
    }

    /// What begins near an edge of the screen begins at the margin, or inside a card at twice that. The same on the other side, for
    /// what stands there by itself: lines of prose from the left end where their words do. A symbol is up to 2 pt narrower than the
    /// place it has, and a word in the legend of a chart begins after its dot.
    func testAllStandsOnTheSameLines() throws {
        for name in ["projects", "overview", "project dev", "project ops", "agents", "ops", "security", "releases", "machines", "machine", "machine updates", "models", "usage", "history", "app releases", "app release", "websites", "website", "cloudflare", "cloudflare meter", "cloudflare worker"] {
            open(Self.pages[name] ?? [])
            sleep(2)
            let snapshot = try app.scrollViews.allElementsBoundByIndex.last { $0.frame.minX == 0 && $0.frame.height > 300 }?.snapshot()
            let width = app.frame.width, lines = [Self.margin, 2 * Self.margin]
            func look(_ element: XCUIElementSnapshot) {
                // It stands on the lines as a whole, and its choices inside its rim.
                if element.identifier == "switch" { return }
                // What scrolls sideways stands where a finger leaves it.
                if element.elementType == .scrollView, element.frame.height < 300 { return }
                let frame = element.frame, isSeen = [.staticText, .button, .link].contains(element.elementType) && !element.label.isEmpty && element.identifier != "height"
                if isSeen, frame.width > 0, frame.minX >= 0, frame.maxX <= width {
                    if frame.minX < 43 { XCTAssertTrue(lines.contains { (-1...2).contains(frame.minX - $0) }, "\(name): \(element.label.prefix(40)) begins at \(frame.minX)") }
                    if frame.maxX > width - 43, frame.width > 20, frame.minX > width / 2 { XCTAssertTrue(lines.contains { abs(width - $0 - frame.maxX) <= 1.5 }, "\(name): \(element.label.prefix(40)) ends \(width - frame.maxX) before the edge") }
                }
                element.children.forEach(look)
            }
            if let snapshot { look(snapshot) } else { XCTFail("\(name) does not scroll") }
        }
    }

    /// Scrolled to its end, nothing of a page is under the bar.
    func testTheEndOfAPageIsAboveTheBar() {
        for name in ["projects", "overview", "project ops", "agents", "ops", "machines", "machine", "machine updates", "usage"] {
            open(Self.pages[name] ?? [], "-bottom")
            sleep(3)
            // On an iPad it stands at the top.
            let tabs = app.tabBars.firstMatch, bar = tabs.exists ? tabs.frame.minY : app.frame.height, width = app.frame.width
            // All at once: the page reads anew while it is looked at, and an element asked for by its number may be gone.
            guard let page = try? app.scrollViews.firstMatch.snapshot() else {
                XCTFail("\(name) does not scroll")
                continue
            }
            var ends: [CGFloat] = []
            func look(_ element: any XCUIElementSnapshot) {
                let frame = element.frame
                if [.button, .staticText].contains(element.elementType), frame.minX > -1, frame.maxX < width + 1, frame.height > 0 { ends.append(frame.maxY) }
                element.children.forEach(look)
            }
            look(page)
            XCTAssertFalse(ends.isEmpty, "\(name) shows nothing")
            XCTAssertLessThanOrEqual(ends.max() ?? 0, bar + 1, "\(name) ends under the bar")
        }
    }
}
