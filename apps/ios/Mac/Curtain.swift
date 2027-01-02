import AppKit
import MisotoTheme
import SwiftUI

/// Hides every window while the app is locked.
@MainActor
final class Curtain {
    private var covers: [NSView] = []

    func close(for lock: Lock) {
        for window in NSApp.windows where window.contentView != nil && window.styleMask.contains(.titled) {
            guard let root = window.contentView, !covers.contains(where: { $0.superview === root }) else { continue }
            let cover = NSHostingView(rootView: LockPage(lock: lock).misotoTheme(.touchstone))
            (cover.frame, cover.autoresizingMask) = (root.bounds, [.width, .height])
            root.addSubview(cover)
            covers.append(cover)
        }
    }

    func open() {
        let gone = covers
        covers = []
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            for cover in gone { cover.animator().alphaValue = 0 }
        } completionHandler: { MainActor.assumeIsolated { for cover in gone { cover.removeFromSuperview() } } }
    }
}
