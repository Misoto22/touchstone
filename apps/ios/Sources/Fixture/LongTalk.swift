#if DEBUG && os(macOS)
import AppKit
import SwiftUI

/// `-fixture -long -measure -tab sessions` opens a long session, scrolls through it, and says on the error stream for how long the main
/// thread was busy at a time. What counts is an optimized build: `-configuration Release SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG`.
@MainActor
enum LongTalk {
    private static var began = 0.0
    private static var stretches: [Double] = []
    /// All of them from one picture to the next.
    private static var frames: [Double] = []
    /// Instructions and cycles of this thread: how fast it runs depends on what else this Mac does, and how much it does does not.
    private static var counted: (UInt64, UInt64) = (0, 0)
    private static let counts = dlsym(dlopen(nil, RTLD_NOW), "thread_selfcounts").map { unsafeBitCast($0, to: (@convention(c) (Int32, UnsafeMutableRawPointer, Int) -> Int32).self) }
    private static func count() -> (UInt64, UInt64) {
        var now: (UInt64, UInt64) = (0, 0)
        _ = counts?(1, &now, 16)
        return now
    }

    private static var link: CADisplayLink?
    private static var mover: Mover?

    static func measure(_ app: AppModel) {
        // From when the thread wakes until it sleeps again, with everything that is drawn for it.
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.allActivities.rawValue, true, .max) { _, activity in
            MainActor.assumeIsolated {
                if activity == .afterWaiting || activity == .entry { began = busy() }
                if activity == .beforeWaiting || activity == .exit, began > 0 { stretches.append((busy() - began) * 1000); began = 0 }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        Task {
            try? await Task.sleep(for: .seconds(4))
            // As when somebody reads: what is under the pointer is looked up with each picture.
            if let window = NSApp.windows.filter(\.isVisible).max(by: { $0.frame.width < $1.frame.width }) {
                window.setFrameOrigin(CGPoint(x: NSEvent.mouseLocation.x - window.frame.width * 0.6, y: NSEvent.mouseLocation.y - window.frame.height * 0.5))
            }
            for name in ["opened", "opened again"] {
                begin()
                app.paths[app.tab] = [.session(.init(machine: "studio", provider: "claude", id: "s1"))]
                try? await Task.sleep(for: .seconds(2.5))
                tell(name)
                if name == "opened" { app.paths[app.tab] = []; try? await Task.sleep(for: .seconds(1)) }
            }
            begin()
            try? await Task.sleep(for: .seconds(2))
            tell("still")
            for (name, way) in [("scrolled up", 20.0), ("scrolled down", -20), ("flung up", 60), ("flung down", -60)] where !CommandLine.arguments.contains("-flung") || way.magnitude > 20 {
                begin()
                let moved = await scroll(by: way, for: way.magnitude > 20 ? 6 : 3)
                stretches = frames
                tell("\(name) \(Int(moved)) points")
            }
            exit(0)
        }
    }

    /// Seconds of work of this thread. Other programs that are busy do not count.
    private static func busy() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }

    private static func begin() { (stretches, frames, counted) = ([], [], count()) }

    private static func tell(_ what: String) {
        let sorted = stretches.sorted(), sum = sorted.reduce(0, +)
        func part(_ share: Double) -> Double { sorted.isEmpty ? 0 : sorted[Int(Double(sorted.count) * share)] }
        let line = String(format: "%@: longest %.1f ms, 95%% under %.1f, 99%% under %.1f, %d over 8 ms, %.0f ms in all\n", what, sorted.last ?? 0, part(0.95), part(0.99), sorted.count { $0 > 8 }, sum)
        let now = count(), done = (Double(now.0 &- counted.0), Double(now.1 &- counted.1))
        let isPointedAt = NSApp.windows.contains { $0.isVisible && $0.frame.contains(NSEvent.mouseLocation) }
        FileHandle.standardError.write(Data((line + String(format: "   %.2f G instructions, at %.1f GHz%@\n", done.0 / 1e9, done.1 / sum / 1e6, isPointedAt ? ", under the pointer" : "")).utf8))
    }

    /// As with two fingers, so many points with each picture.
    private static func scroll(by points: Double, for seconds: Double) async -> Double {
        func views(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(views) }
        guard let window = NSApp.windows.filter(\.isVisible).max(by: { $0.frame.width < $1.frame.width }), let root = window.contentView,
            let view = views(root).filter({ $0.hasVerticalScroller || $0.documentView?.frame.height ?? 0 > $0.frame.height }).max(by: { $0.frame.width < $1.frame.width })
        else { return -1 }
        let mover = Mover(view: view, points: points), link = view.displayLink(target: mover, selector: #selector(Mover.move))
        (self.mover, self.link) = (mover, link)
        link.add(to: .main, forMode: .common)
        try? await Task.sleep(for: .seconds(seconds))
        link.invalidate()
        mover.send(.ended)
        return mover.moved
    }

    @MainActor private final class Mover: NSObject {
        let view: NSScrollView, points: Double
        var moved = 0.0
        private var hasBegun = false

        init(view: NSScrollView, points: Double) { (self.view, self.points) = (view, points) }

        @objc func move() {
            if hasBegun { LongTalk.frames.append(LongTalk.stretches.reduce(0, +)) }
            LongTalk.stretches = []
            send(hasBegun ? .changed : .began)
            hasBegun = true
            moved += points
        }

        func send(_ phase: NSEvent.Phase) {
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: phase == .ended ? 0 : Int32(points), wheel2: 0, wheel3: 0) else { return }
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase == .began ? 1 : phase == .changed ? 2 : 4)
            if let window = view.window { event.location = CGPoint(x: window.frame.midX, y: (NSScreen.screens[0].frame.height) - window.frame.midY) }
            if let event = NSEvent(cgEvent: event) { view.scrollWheel(with: event) }
        }
    }
}
#endif
