import AppKit
import SwiftUI

/// The screen of another Mac under the pointer of this one. What is done here is done there: clicks, dragging, scrolling and every key
/// that macOS leaves to an app. Two fingers that part make the picture larger, which then follows the pointer to its edges, or what is
/// on the Mac where `pinchesThere`.
struct MacGlass: NSViewRepresentable {
    var film: MacFilm
    /// Of its pictures.
    var size: CGSize?
    var pinchesThere = false
    var tell: (MacScreenWish) -> Void
    /// How many times as large as it fits.
    var zoomed: (CGFloat) -> Void

    func makeNSView(context _: Context) -> Glass { Glass(film.layer) }

    func updateNSView(_ glass: Glass, context _: Context) {
        (glass.tell, glass.zoomed, glass.pinchesThere) = (tell, zoomed, pinchesThere)
        if let size, size != glass.size { glass.size = size }
    }

    final class Glass: NSView {
        var tell: (MacScreenWish) -> Void = { _ in }
        var zoomed: (CGFloat) -> Void = { _ in }
        var pinchesThere = false
        var size = CGSize.zero { didSet { needsLayout = true } }
        private let film: CALayer
        private var zoom: CGFloat = 1
        /// Where the pointer is, in shares of this view.
        private var eye = CGPoint(x: 0.5, y: 0.5)
        private var told = TimeInterval.zero
        private var pinched: CGFloat = 1
        /// How far the fingers went last, and when, for what rolls on.
        private var pace = CGVector.zero
        private var scrolledAt = TimeInterval.zero

        init(_ film: CALayer) {
            self.film = film
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = true
            layer?.addSublayer(film)
        }

        @available(*, unavailable) required init?(coder _: NSCoder) { nil }

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
        override func viewDidMoveToWindow() { window?.makeFirstResponder(self) }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
        }

        override func layout() {
            super.layout()
            guard size.width > 0, size.height > 0, bounds.width > 0 else { return }
            let share = min(bounds.width / size.width, bounds.height / size.height) * zoom
            let whole = CGSize(width: size.width * share, height: size.height * share)
            func start(_ whole: CGFloat, _ room: CGFloat, _ eye: CGFloat) -> CGFloat { whole <= room ? (room - whole) / 2 : (room - whole) * eye }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            film.frame = CGRect(x: start(whole.width, bounds.width, eye.x), y: start(whole.height, bounds.height, eye.y), width: whole.width, height: whole.height)
            CATransaction.commit()
        }

        private func look(_ event: NSEvent) {
            guard zoom > 1 else { return }
            let at = convert(event.locationInWindow, from: nil)
            eye = CGPoint(x: min(max(at.x / max(bounds.width, 1), 0), 1), y: min(max(at.y / max(bounds.height, 1), 0), 1))
            needsLayout = true
            layoutSubtreeIfNeeded()
        }

        private func place(_ event: NSEvent) -> [Double] {
            let at = convert(event.locationInWindow, from: nil), frame = film.frame
            return [min(max((at.x - frame.minX) / max(frame.width, 1), 0), 1), min(max((at.y - frame.minY) / max(frame.height, 1), 0), 1)]
        }

        // MARK: the pointer

        override func mouseMoved(with event: NSEvent) { move(event) }
        override func mouseDragged(with event: NSEvent) { move(event) }

        private func move(_ event: NSEvent) {
            look(event)
            guard event.timestamp - told > 0.015 else { return }
            told = event.timestamp
            tell(.init(act: "move", at: place(event)))
        }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            tell(.init(act: "down", at: place(event), count: min(max(event.clickCount, 1), 3)))
        }

        override func mouseUp(with event: NSEvent) { tell(.init(act: "up", at: place(event), count: min(max(event.clickCount, 1), 3))) }
        override func rightMouseDown(with event: NSEvent) { tell(.init(act: "click", at: place(event), side: "right")) }

        override func scrollWheel(with event: NSEvent) {
            // What rolls on is told once, as a speed, and not for a second over the line.
            guard event.momentumPhase.isEmpty, film.frame.width > 0 else { return }
            let by = CGVector(dx: event.scrollingDeltaX / film.frame.width, dy: event.scrollingDeltaY / film.frame.height)
            guard event.hasPreciseScrollingDeltas else {
                tell(.init(act: "scroll", at: place(event), by: [by.dx * 12, by.dy * 12]))
                return
            }
            let since = max(event.timestamp - scrolledAt, 0.004)
            switch event.phase {
            case .began: wheel(event, by, "began")
            case .changed: wheel(event, by, "changed")
            case .ended, .cancelled:
                var wish = MacScreenWish(act: "scroll", at: place(event), by: [0, 0], phase: "ended")
                // Fingers that rested before they left throw nothing.
                if since < 0.05 { wish.speed = [pace.dx, pace.dy] }
                tell(wish)
            default: break
            }
            if event.phase == .changed {
                pace = CGVector(dx: pace.dx * 0.5 + by.dx / since * 0.5, dy: pace.dy * 0.5 + by.dy / since * 0.5)
            } else if event.phase == .began { pace = .zero }
            scrolledAt = event.timestamp
        }

        private func wheel(_ event: NSEvent, _ by: CGVector, _ phase: String) { tell(.init(act: "scroll", at: place(event), by: [by.dx, by.dy], phase: phase)) }

        override func magnify(with event: NSEvent) {
            if pinchesThere {
                pinched *= 1 + event.magnification
                guard pinched > 1.2 || pinched < 1 / 1.2 else { return }
                tell(.init(act: "press", button: pinched > 1 ? "=" : "-", with: ["command"]))
                pinched = 1
                return
            }
            zoom = min(max(zoom * (1 + event.magnification), 1), 6)
            look(event)
            needsLayout = true
            if event.phase == .ended { zoomed(zoom) }
        }

        override func smartMagnify(with event: NSEvent) {
            zoom = zoom > 1 ? 1 : 2
            look(event)
            needsLayout = true
            zoomed(zoom)
        }

        // MARK: the keys

        private static let named: [UInt16: String] = [
            36: "return", 76: "return", 48: "tab", 49: "space", 51: "delete", 117: "forward_delete", 53: "escape", 123: "left", 124: "right", 125: "down", 126: "up", 115: "home", 119: "end", 116: "page_up", 121: "page_down",
        ]

        /// Before the menus of this app get it, apart from what closes or hides it.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self, event.type == .keyDown, event.modifierFlags.contains(.command) else { return false }
            if ["q", "h", "m"].contains(event.charactersIgnoringModifiers?.lowercased()) { return false }
            return press(event)
        }

        override func keyDown(with event: NSEvent) {
            if !press(event), let text = event.characters, !text.isEmpty { tell(.init(act: "type", text: text)) }
        }

        private func press(_ event: NSEvent) -> Bool {
            let flags = event.modifierFlags
            var with: [String] = []
            for (flag, name) in [(NSEvent.ModifierFlags.command, "command"), (.control, "control"), (.option, "option"), (.shift, "shift")] where flags.contains(flag) { with.append(name) }
            let name = Self.named[event.keyCode]
            // A letter with Shift or Option alone is another letter, and is typed as it is.
            guard name != nil || flags.contains(.command) || flags.contains(.control), let key = name ?? event.characters(byApplyingModifiers: [])?.lowercased(), !key.isEmpty else { return false }
            tell(.init(act: "press", button: key, with: with))
            return true
        }
    }
}
