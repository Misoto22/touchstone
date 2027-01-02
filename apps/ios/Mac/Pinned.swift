import AppKit

/// A window that can be moved works out from every view where it can be taken by the pointer, again for each picture in which something in it
/// has another place. That is up to a quarter of such a picture, and nobody takes the window by its bar while a page or a line is in the hand.
@MainActor enum Pinned {
    private static var held: [ObjectIdentifier: ContinuousClock.Instant] = [:]
    private static let pause = Duration.milliseconds(150)

    /// The window stays where it is until nothing moves in it any more. Said with every picture.
    static func hold(_ window: NSWindow?) {
        guard let window else { return }
        let id = ObjectIdentifier(window), isNew = held[id] == nil
        guard isNew ? window.isMovable : true else { return }
        held[id] = .now + pause
        guard isNew else { return }
        window.isMovable = false
        Task {
            while let end = held[id], end > .now { try? await Task.sleep(until: end, clock: .continuous) }
            held[id] = nil
            window.isMovable = true
        }
    }

    /// While any page is scrolled.
    static func followsScrolling() {
        for name in [NSScrollView.willStartLiveScrollNotification, NSScrollView.didLiveScrollNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
                // AppKit tells it on the main thread.
                nonisolated(unsafe) let view = note.object as? NSView
                MainActor.assumeIsolated { hold(view?.window) }
            }
        }
    }
}
