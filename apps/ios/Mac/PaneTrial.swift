#if DEBUG
import AppKit
import SwiftUI

/// Panes as a picture or a measurement wants them, with made-up data. `-beside changes` or `-beside mini/s8` puts that beside what is open,
/// and `-desk quarters` parts the desk and fills it with the latest sessions, or with `-empty` leaves it to be filled. `-measure line` moves
/// a line for some seconds while a session writes, and says how long the app was busy for each picture; `open`, `swap`, `layout` and `rest`
/// do the same for what their names say. With `-silent` no session writes. `-wide 700` is the width of the window. `-drag "300,26 900,400"` presses at the first of these points, counted from the top left, and goes to
/// the others; with `-hold` it stays there, and with `-own` they are those of the
/// window of one session. The pointer of the one at the Mac is left alone.
/// `-back 4000` says what is away and how far each page is from its end, and then reads that far back in all of them.
/// `-strike "control option right|command w"` strikes those keys, and says after each what the desk and the windows are. Compiled out of Release.
@MainActor
enum PaneTrial {
    private static let talks = [("studio", "s1"), ("studio", "s3"), ("mini", "s8"), ("studio", "s6"), ("studio", "s7"), ("mini", "s4")].map { TalkKey(machine: $0.0, provider: "claude", id: $0.1) }
    private static var clock: Clock?

    static func begin(_ app: AppModel, _ value: (String) -> String?, _ has: (String) -> Bool, files: FilesOf?, line: Int?) {
        if let beside = value("-beside") {
            let parts = beside.split(separator: "/").map(String.init)
            let place: Place? = beside.hasPrefix("file:") ? files.map { .file($0, String(beside.dropFirst(5)), line: line) } : parts.count == 2 ? .session(.init(machine: parts[0], provider: "claude", id: parts[1])) : app.session(in: .part).map { .changes($0) }
            if let place { app.restore(KeptDesk(tree: PaneTree(PaneLayout.halves.node), panes: [.init(id: 0, pages: app[.part], goesWith: nil), .init(id: 1, pages: [place], goesWith: parts.count == 2 ? nil : 0)], tab: app.tab.rawValue, front: 0)) }
        }
        if let layout = value("-desk").flatMap(PaneLayout.init) {
            if has("-empty") { later(1) { app.lay(out: layout, with: 0) } } else {
                let keys = talks.filter { $0 != app.session(in: .part) }
                app.restore(KeptDesk(tree: PaneTree(layout.node), panes: (0..<layout.count).map { .init(id: $0, pages: $0 == 0 ? app[.part] : [.session(keys[$0 - 1])], goesWith: nil) }, tab: app.tab.rawValue, front: 0))
            }
        }
        if has("-layouts") { later(1.5) { app.desk.choosesLayout = 0 } }
        if let way = value("-drag") { let holds = has("-hold"), inOwn = has("-own"); later(value("-drags").flatMap(Double.init) ?? 2) { drag(way.split(separator: " ").compactMap(point), holds: holds, inOwn: inOwn) } }
        if let far = value("-back").flatMap(Double.init) { later(6) { readBack(far, app) } }
        if has("-aside") { later(3) { if let key = app.desk.open.last.flatMap({ app.session(in: $0.way) }) { app.ask(beside: app.reader(of: key).key, .question) } } }
        if let keys = value("-strike") { later(3) { strike(keys.split(separator: "|").map(String.init), app) } }
        if let wide = value("-wide").flatMap(Double.init) { later(0.5) { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.setContentSize(NSSize(width: wide, height: 820)) } }
        if let what = value("-measure") { later(4) { measure(what, app) } }
    }

    private static func later(_ seconds: Double, _ act: @escaping @MainActor () -> Void) {
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            act()
        }
    }

    private static func readBack(_ far: Double, _ app: AppModel) {
        func scrolls(in view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrolls) }
        let all = NSApp.windows.compactMap(\.contentView).flatMap(scrolls).filter { ($0.documentView?.frame.height ?? 0) > $0.frame.height + far }
        Task {
            for scroll in all { tell("from the end: \(Int((scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.maxY + scroll.contentInsets.bottom))") }
            for _ in 0..<(far > 0 ? 40 : 0) {
                for scroll in all {
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: scroll.contentView.bounds.minY - far / 40))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private static func tell(_ words: String) { FileHandle.standardOutput.write(Data((words + "\n").utf8)) }

    private static func strike(_ keys: [String], _ app: AppModel) {
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) else { return }
        let signs: [String: (Int, UInt16)] = ["left": (NSLeftArrowFunctionKey, 123), "right": (NSRightArrowFunctionKey, 124), "down": (NSDownArrowFunctionKey, 125), "up": (NSUpArrowFunctionKey, 126), "return": (13, 36)]
        func say(_ name: String) {
            let menu = NSApp.windowsMenu?.items.map(\.title).filter { $0.contains("/") } ?? []
            print(name, "-> at", app.desk.tree.placed, "behind", app.desk.tree.behind, "front", app.side, "whole", app.desk.whole as Any, "menu", app.desk.choosesLayout as Any, "windows", NSApp.windows.filter(\.isVisible).map(\.title).filter { !$0.isEmpty }, menu)
            fflush(stdout)
        }
        Task {
            say("begin")
            for words in keys {
                let parts = words.split(separator: " ").map(String.init), sign = signs[parts.last ?? ""]
                var flags: NSEvent.ModifierFlags = sign.map { $0.1 > 100 ? [.function, .numericPad] : [] } ?? []
                for part in parts { if part == "command" { flags.insert(.command) } else if part == "option" { flags.insert(.option) } else if part == "control" { flags.insert(.control) } }
                let text = sign.flatMap { UnicodeScalar($0.0).map(String.init) } ?? parts.last ?? ""
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: sign?.1 ?? 0)
                if let event { NSApp.postEvent(event, atStart: false) }
                try? await Task.sleep(for: .milliseconds(500))
                say(words)
            }
        }
    }

    private static func point(_ text: Substring) -> CGPoint? {
        let all = text.split(separator: ",").compactMap { Double($0) }
        return all.count == 2 ? CGPoint(x: all[0], y: all[1]) : nil
    }

    private static func drag(_ way: [CGPoint], holds: Bool, inOwn: Bool) {
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == !inOwn && $0.isVisible }), let first = way.first, let last = way.last else { return }
        let pad = window.attachedSheet ?? window
        // What is in front of it would take what is let go.
        for window in NSApp.windows where window.title.contains("/") { window.level = .floating }
        func send(_ type: NSEvent.EventType, _ at: CGPoint) {
            let place = NSPoint(x: at.x, y: pad.frame.height - at.y)
            guard let event = NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: pad.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            NSApp.postEvent(event, atStart: false)
        }
        Task {
            send(.leftMouseDown, first)
            for (from, to) in zip(way, way.dropFirst()) {
                for step in 1...30 {
                    let share = Double(step) / 30
                    send(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * share, y: from.y + (to.y - from.y) * share))
                    try? await Task.sleep(for: .milliseconds(10))
                }
            }
            if !holds { send(.leftMouseUp, last) }
            try? await Task.sleep(for: .seconds(1))
            for window in NSApp.windows where window.title.contains("/") { tell("\(window.title) \(window.frame)") }
        }
    }

    private static func measure(_ what: String, _ app: AppModel) {
        let desk = app.desk, flowing = CommandLine.arguments.contains("-silent") ? nil : desk.open.last.flatMap { app.session(in: $0.way) }.map { app.reader(of: $0).flowing }
        let writes = Task {
            var at = 0
            while !Task.isCancelled {
                flowing?.take(Flown(id: 7, text: at % 12 == 11 ? "\n\n" : "The cart is read before the storage is ready. ", isFirst: at == 0, isWhole: false))
                at += 1
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
        func lines() -> [PaneTree.Line] { desk.tree.lines(in: CGRect(origin: .zero, size: desk.size)) }
        let clock = Clock()
        self.clock = clock
        Task {
            try? await Task.sleep(for: .seconds(5))
            switch what {
            case "line":
                desk.hold()
                clock.run { time in
                    for line in lines() { desk.share(of: line, 0.5 + 0.12 * sin(time * 3) * (line.axis == .across ? 1 : 0.6)) }
                }
                try? await Task.sleep(for: .seconds(4))
                clock.say("line moved")
                clock.start()
                clock.run { _ in }
                desk.letGo()
                try? await Task.sleep(for: .seconds(0.5))
                clock.say("line let go")
            case "swap", "layout", "whole":
                clock.run { _ in }
                for turn in 0..<8 {
                    switch what {
                    case "swap": app.move(desk.tree.placed[0], to: .on(desk.tree.placed[1]))
                    case "whole": app.fillDesk(.part)
                    default: app.lay(out: [.quarters, .stacked][turn % 2], with: 0)
                    }
                    try? await Task.sleep(for: .milliseconds(500))
                }
                clock.say(what)
            case "open":
                for key in talks where app.way(showing: .session(key)) == nil {
                    await app.reader(of: key).read(app.client)
                    clock.start()
                    app.open(beside: .session(key))
                    clock.run { _ in }
                    try? await Task.sleep(for: .milliseconds(700))
                    clock.say("open \(key.id)")
                    app.close(app.side)
                    try? await Task.sleep(for: .milliseconds(700))
                }
            default:
                clock.run { _ in }
                try? await Task.sleep(for: .seconds(4))
                clock.say(what)
            }
            writes.cancel()
            exit(0)
        }
    }

    /// How long the app was busy each time it woke up, which is what a picture costs on this side, and how even the pictures came.
    @MainActor private final class Clock: NSObject {
        private var link: CADisplayLink?
        private var tick: (Double) -> Void = { _ in }
        private var busy: [Double] = [], gaps: [Double] = [], last: CFTimeInterval?, woke = CACurrentMediaTime(), began = CACurrentMediaTime(), used = Clock.processor()

        override init() {
            super.init()
            for (kind, order) in [(CFRunLoopActivity.afterWaiting, Int.min), (.beforeWaiting, Int.max)] {
                CFRunLoopAddObserver(CFRunLoopGetMain(), CFRunLoopObserverCreateWithHandler(nil, kind.rawValue, true, order) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if kind == .afterWaiting { self.woke = CACurrentMediaTime() } else { self.busy.append((CACurrentMediaTime() - self.woke) * 1000) }
                    }
                }, .commonModes)
            }
        }

        func run(_ tick: @escaping (Double) -> Void) {
            self.tick = tick
            if link == nil {
                link = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.contentView?.displayLink(target: self, selector: #selector(step))
                link?.preferredFrameRateRange = CAFrameRateRange(minimum: 120, maximum: 144, preferred: 120)
                link?.add(to: .main, forMode: .common)
            }
            start()
        }

        func start() { (busy, gaps, last, began, used) = ([], [], nil, CACurrentMediaTime(), Self.processor()) }

        @objc private func step(_ link: CADisplayLink) {
            if let last { gaps.append((link.timestamp - last) * 1000) }
            last = link.timestamp
            tick(link.timestamp - began)
        }

        func say(_ name: String) {
            let wall = CACurrentMediaTime() - began, share = (Self.processor() - used) / wall * 100, all = busy.sorted(), even = gaps.sorted()
            func at(_ list: [Double], _ share: Double) -> Double { list.isEmpty ? 0 : list[min(Int(Double(list.count) * share), list.count - 1)] }
            print(String(format: "%@: busy median %.1f 95%% %.1f 99%% %.1f most %.1f ms, over 8 ms %d of %d; pictures %.0f a second, gap median %.1f most %.1f ms; processor %.0f%%", name, at(all, 0.5), at(all, 0.95), at(all, 0.99), all.last ?? 0, all.count { $0 > 8 }, all.count, Double(even.count) / wall, at(even, 0.5), even.last ?? 0, share))
            fflush(stdout)
        }

        private static func processor() -> Double {
            var use = rusage()
            getrusage(RUSAGE_SELF, &use)
            return Double(use.ru_utime.tv_sec + use.ru_stime.tv_sec) + Double(use.ru_utime.tv_usec + use.ru_stime.tv_usec) / 1e6
        }
    }
}
#endif
