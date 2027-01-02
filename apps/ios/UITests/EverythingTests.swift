import XCTest

/// Presses everything that can be pressed, each from a fresh start, and goes on with what comes up. It takes long, and so runs only when
/// it is asked for: `TEST_RUNNER_EVERYTHING=0/3`, the first of three parts that can run beside each other.
@MainActor
final class EverythingTests: XCTestCase {
    private struct Thing: Hashable { var type: UInt, label, name: String, nth: Int }
    private struct Way { var root: [String], path: [Thing], next: Thing, head: String }
    private struct Look { var things: [(Thing, CGRect)] = [], all: [String] = [], head = "" }

    private let app = XCUIApplication()
    private static let roots: [[String]] = [
        ["-welcome"], ["-tab", "projects"], ["-tab", "sessions"], ["-tab", "agents"], ["-tab", "ops"], ["-tab", "machines"], ["-settings"],
        ["-away"], ["-offline"], ["-screen", "studio"], ["-screen", "studio", "-locked"], ["-screen", "studio", "-asks"], ["-terminal", "studio"],
    ]
    private static let pressed: Set<XCUIElement.ElementType> = [.button, .link, .switch, .textField, .textView, .secureTextField, .searchField, .slider, .menuItem, .tab, .segmentedControl]

    override func setUp() async throws { continueAfterFailure = true }

    func testEverythingDoesSomething() throws {
        guard let part = ProcessInfo.processInfo.environment["EVERYTHING"]?.split(separator: "/").compactMap({ Int($0) }), part.count == 2 else { throw XCTSkip("Only when it is asked for") }
        let end = Date() + (ProcessInfo.processInfo.environment["MINUTES"].flatMap(Double.init) ?? 30) * 60
        var ways: [Way] = [], seen: Set<String> = [], pages: Set<String> = [], done = 0
        func add(_ look: Look, _ root: [String], _ path: [Thing], but had: Set<Thing> = []) {
            for (thing, _) in look.things where !had.contains(thing) && seen.insert("\(look.head)›\(thing.type)\(thing.label)\(thing.name)\(min(thing.nth, 1))").inserted { ways.append(.init(root: root, path: path, next: thing, head: look.head)) }
        }
        for (index, root) in Self.roots.enumerated() where index % part[1] == part[0] {
            let look = start(root)
            say("ROOT", root.joined(separator: " "), look.head, "\(look.things.count) things")
            keep("root \(index)")
            add(look, root, [])
        }
        while !ways.isEmpty, Date() < end {
            let way = ways.removeFirst()
            var look = start(way.root)
            var isLost = false
            for thing in way.path { if touch(thing, look) { look = settle() } else { isLost = true; break } }
            guard !isLost else { say("LOST", way.head, way.next.label); continue }
            let before = look, picture = app.screenshot().pngRepresentation
            guard touch(way.next, look) else { say("GONE", way.head, way.next.label); continue }
            look = settle(after: before)
            done += 1
            let isAlive = app.state == .runningForeground
            let result = !isAlive ? "CRASH" : look.all != before.all ? "ok" : app.screenshot().pngRepresentation != picture ? "drawn" : way.next.type == XCUIElement.ElementType.link.rawValue ? "outside" : "SAME"
            say(result, "\(done)", way.root.joined(separator: " "), way.path.map(\.label).joined(separator: " > "), "\(way.next.type) \(way.next.label) \(way.next.name)#\(way.next.nth)", "→ \(look.head)")
            XCTAssertTrue(isAlive, "\(way.next.label) ends the app")
            guard isAlive, result == "ok" else { continue }
            if pages.insert(look.things.map { "\($0.0.type)\($0.0.label)" }.sorted().joined()).inserted { keep("\(done)") }
            if way.path.count < 5 { add(look, way.root, way.path + [way.next], but: look.head == before.head ? Set(before.things.map(\.0)) : []) }
        }
        say("END", "\(done) pressed", "\(ways.count) left", "\(pages.count) pages")
    }

    private func say(_ words: String...) { print("E2E\t" + words.joined(separator: "\t")) }

    private func keep(_ name: String) {
        let picture = XCTAttachment(image: app.screenshot().image, quality: .medium)
        (picture.name, picture.lifetime) = (name, .keepAlways)
        add(picture)
    }

    private func start(_ root: [String]) -> Look {
        app.launchArguments = ["-fixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_AU"] + root
        app.launch()
        return settle()
    }

    private func settle(after before: Look? = nil) -> Look {
        let end = Date() + (before == nil ? 4 : 2)
        var last = look()
        while Date() < end {
            usleep(200_000)
            let next = look()
            if next.all == last.all, next.all.count > 8, before.map({ next.all != $0.all }) ?? true { return next }
            last = next
        }
        return last
    }

    private func look() -> Look {
        var look = Look(), count: [String: Int] = [:]
        func walk(_ each: any XCUIElementSnapshot) {
            let plain = String(each.label.map { $0.isNumber ? "0" : $0 }), value = (each.value as? String) ?? ""
            look.all.append("\(each.elementType.rawValue)|\(plain)|\(each.identifier)|\(String(value.map { $0.isNumber ? "0" : $0 }))|\(each.isEnabled)|\(each.isSelected)")
            if each.elementType == .navigationBar || look.head.isEmpty && each.elementType == .staticText { look.head = each.elementType == .navigationBar && !each.identifier.isEmpty && !each.identifier.hasPrefix("_") ? each.identifier : plain }
            if Self.pressed.contains(each.elementType), each.isEnabled, each.frame.width > 1 {
                let key = "\(each.elementType.rawValue)\(plain)\(each.identifier)", nth = count[key, default: 0]
                count[key] = nth + 1
                look.things.append((.init(type: each.elementType.rawValue, label: plain, name: each.identifier, nth: nth), each.frame))
            }
            each.children.forEach(walk)
        }
        if let all = try? app.snapshot() { walk(all) }
        return look
    }

    private func touch(_ thing: Thing, _ look: Look) -> Bool {
        var place = look.things.first { $0.0 == thing }?.1
        let whole = app.frame
        // Down the page, until it is in sight.
        for _ in 0..<8 {
            guard let now = place else { return false }
            let middle = CGPoint(x: now.midX, y: now.midY)
            if whole.insetBy(dx: 2, dy: 60).contains(middle) || middle.y > whole.maxY - 100 && now.maxY <= whole.maxY && thing.type != XCUIElement.ElementType.button.rawValue || now.maxY <= whole.maxY && now.minY >= 0 && middle.x < whole.maxX && middle.x > 0 {
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: thing.type == XCUIElement.ElementType.switch.rawValue ? now.maxX - 30 : middle.x, dy: middle.y)).tap()
                if [.textField, .textView, .searchField].contains(XCUIElement.ElementType(rawValue: thing.type)), app.keyboards.firstMatch.waitForExistence(timeout: 1.5) { app.typeText(thing.label.contains("ddress") ? "studio:8642" : "lantern") }
                return true
            }
            if middle.x >= whole.maxX || middle.x <= 0 {
                // Along its own row: a swipe in the middle of the screen moves another one.
                let isRight = middle.x >= whole.maxX, line = app.coordinate(withNormalizedOffset: .zero)
                line.withOffset(CGVector(dx: whole.width * (isRight ? 0.8 : 0.2), dy: middle.y)).press(forDuration: 0.05, thenDragTo: line.withOffset(CGVector(dx: whole.width * (isRight ? 0.25 : 0.75), dy: middle.y)))
            } else if middle.y > whole.midY { app.swipeUp(velocity: .slow) } else { app.swipeDown(velocity: .slow) }
            usleep(300_000)
            place = self.look().things.first { $0.0 == thing }?.1
        }
        return false
    }
}
