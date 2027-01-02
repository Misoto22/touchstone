import AppKit
import MisotoTheme
import SwiftUI

/// The lines of an open menu, and the one that the pointer or the keys are on.
@MainActor @Observable
final class MenuModel {
    struct Line {
        var frame: CGRect
        var isEnabled: Bool
        var act: () -> Void
    }

    var on: UUID?
    /// What the keys came to, which has to be in sight.
    var wanted: UUID?
    @ObservationIgnored var lines: [UUID: Line] = [:]
    @ObservationIgnored var close: () -> Void = {}

    func point(at place: CGPoint?) {
        let found = place.flatMap { place in lines.first { $0.value.isEnabled && $0.value.frame.contains(place) }?.key }
        if found != on { on = found }
    }

    /// To the next one that can be chosen, and round at the end.
    func step(_ way: Int) {
        let all = lines.filter(\.value.isEnabled).sorted { $0.value.frame.minY < $1.value.frame.minY }.map(\.key)
        guard !all.isEmpty else { return }
        let next = on.flatMap(all.firstIndex).map { ($0 + way + all.count) % all.count } ?? (way > 0 ? 0 : all.count - 1)
        on = all[next]
        wanted = on
    }

    func choose() { if let on { lines[on]?.act() } }
}

/// What is left around a menu for its shadow.
enum MenuAir { static let size: CGFloat = 30 }

/// Where a menu hangs, and what is in it.
@MainActor
final class MenuAnchor {
    fileprivate weak var view: NSView?
    fileprivate var isDark = false
    /// It holds more than lines: it takes the keys, and menus open from it.
    fileprivate let isPanel: Bool
    fileprivate var left: () -> Void = {}
    fileprivate var items: (MenuModel, CGFloat, UnitPoint, @escaping (CGSize) -> Void) -> AnyView = { _, _, _, _ in AnyView(EmptyView()) }

    nonisolated init(isPanel: Bool = false) { self.isPanel = isPanel }

    private var shown: MenuWindow? { [MenuWindow.shown, MenuWindow.panel].compactMap(\.self).first { $0.anchor === self } }

    func toggle() { if let shown { shown.leave() } else { open(at: nil) } }
    fileprivate func show(_ isOpen: Bool) { if isOpen != (shown != nil) { toggle() } }
    fileprivate func draw() { shown?.draw() }

    /// - Parameter point: On the screen. Nil hangs it under the view.
    fileprivate func open(at point: NSPoint?) {
        guard let view, let window = view.window else { return }
        MenuWindow.shown?.leave()
        if isPanel { MenuWindow.panel?.leave() }
        let place = point.map { NSRect(origin: $0, size: .zero) } ?? window.convertToScreen(view.convert(view.bounds, to: nil))
        MenuWindow(anchor: self, place: place, over: window).open()
    }
}

struct MenuAnchorPoint<Items: View>: NSViewRepresentable {
    var anchor: MenuAnchor
    var items: Items
    var takesRightClick = false
    /// Read here, so that a change from light to dark comes to it as well.
    @Environment(\.self) private var values
    @Environment(\.colorScheme) private var scheme

    func makeNSView(context _: Context) -> Point { Point() }

    func updateNSView(_ view: Point, context _: Context) {
        (view.anchor, view.takesRightClick) = (anchor, takesRightClick)
        (anchor.view, anchor.isDark) = (view, scheme == .dark)
        let items = items, values = values, scheme = scheme
        // What is handed in says that nobody reads the screen aloud, and the list would be told to nobody.
        anchor.items = { model, most, corner, tell in AnyView(MenuCard(model: model, most: most, corner: corner, items: items, tellsSize: tell).environment(\.accessibilityEnabled, true).environment(\.colorScheme, scheme).environment(\.self, values)) }
        anchor.draw()
    }

    final class Point: NSView {
        weak var anchor: MenuAnchor?
        var takesRightClick = false

        /// Anything but a right click goes to what lies under it.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard takesRightClick, let event = NSApp.currentEvent, event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) else { return nil }
            return super.hitTest(point)
        }

        override func rightMouseDown(with _: NSEvent) { anchor?.open(at: NSEvent.mouseLocation) }
        override func mouseDown(with _: NSEvent) { anchor?.open(at: NSEvent.mouseLocation) }
    }
}

/// Where a small panel hangs from the button that opens it. It lies in the same kind of window as a menu.
struct PanelAnchorPoint<Content: View>: NSViewRepresentable {
    @Binding var isOpen: Bool
    var anchor: MenuAnchor
    var width: CGFloat
    var content: Content
    @Environment(\.self) private var values
    @Environment(\.colorScheme) private var scheme

    func makeNSView(context _: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context _: Context) {
        (anchor.view, anchor.isDark) = (view, scheme == .dark)
        let content = content, values = values, scheme = scheme, width = width, isOpen = $isOpen
        anchor.left = { isOpen.wrappedValue = false }
        anchor.items = { _, most, corner, tell in AnyView(PanelCard(width: width, most: most, corner: corner, content: content, tellsSize: tell).environment(\.accessibilityEnabled, true).environment(\.colorScheme, scheme).environment(\.self, values)) }
        anchor.draw()
        // Not while the page is still being drawn.
        let wanted = self.isOpen
        DispatchQueue.main.async { [anchor] in anchor.show(wanted) }
    }

    static func dismantleNSView(_: NSView, coordinator _: ()) { MenuWindow.panel?.leaveIfAlone() }
}

/// Lies over the window without taking the keys from it, and is gone with the first click elsewhere.
private final class MenuWindow: NSPanel {
    static private(set) var shown: MenuWindow?
    /// The one that holds more than a menu. A menu can be open over it.
    static private(set) var panel: MenuWindow?
    private static let gap: CGFloat = 4, margin: CGFloat = 8

    let anchor: MenuAnchor
    private let place: NSRect, room: NSRect, goesUp: Bool, most: CGFloat
    private weak var owner: NSWindow?
    /// What is drawn of it, on the screen.
    private var card = NSRect.zero
    private let model = MenuModel()
    private let host = Host(rootView: AnyView(EmptyView()))
    private var monitor: Any?
    private var watches: [any NSObjectProtocol] = []

    init(anchor: MenuAnchor, place: NSRect, over owner: NSWindow) {
        let room = (owner.screen ?? .main)?.visibleFrame.insetBy(dx: Self.margin, dy: Self.margin) ?? owner.frame
        let below = place.minY - Self.gap - room.minY, above = room.maxY - place.maxY - Self.gap
        // Upwards at the foot of the window, and where the screen ends.
        let foot = place.minY - max(owner.frame.minY, room.minY), head = min(owner.frame.maxY, room.maxY) - place.maxY
        goesUp = (foot < 240 && head > foot && above > 240) || (below < 240 && above > below)
        most = min(anchor.isPanel ? 560 : 460, max(goesUp ? above : below, 120))
        (self.anchor, self.place, self.room, self.owner) = (anchor, place, room, owner)
        super.init(contentRect: NSRect(x: place.minX, y: place.minY, width: 200, height: 100), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        (isOpaque, backgroundColor, hasShadow, level, isReleasedWhenClosed, hidesOnDeactivate) = (false, .clear, false, .popUpMenu, false, false)
        (acceptsMouseMovedEvents, animationBehavior, appearance) = (true, .none, NSAppearance(named: anchor.isDark ? .darkAqua : .aqua))
        host.sizingOptions = []
        host.moved = { [model] in model.point(at: $0) }
        // Inside of a plain view, so that its own size says nothing about the window.
        let ground = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        (host.frame, host.autoresizingMask) = (ground.bounds, [.width, .height])
        ground.addSubview(host)
        contentView = ground
        model.close = { [weak self] in self?.leave() }
    }

    override var canBecomeKey: Bool { anchor.isPanel }

    private var isShown: Bool { (anchor.isPanel ? Self.panel : Self.shown) === self }

    /// Where it grows from.
    private var corner: UnitPoint { goesUp ? (isAtEnd ? .bottomTrailing : .bottomLeading) : isAtEnd ? .topTrailing : .topLeading }

    /// It belongs to a whole line, which says at its end what is chosen: there the others are looked for.
    private var isAtEnd: Bool { !anchor.isPanel && place.width > 280 }

    func draw() { host.rootView = anchor.items(model, most, corner) { [weak self] size in DispatchQueue.main.async { self?.fit(size) } } }

    func open() {
        if anchor.isPanel { Self.panel = self } else { Self.shown = self }
        draw()
        host.layoutSubtreeIfNeeded()
        owner?.addChildWindow(self, ordered: .above)
        if anchor.isPanel { makeKey() }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.takes(event) == true } ? nil : event
        }
        for (name, object) in [(NSApplication.didResignActiveNotification, nil), (NSWindow.didResizeNotification, owner), (NSWindow.willCloseNotification, owner)] as [(Notification.Name, NSWindow?)] {
            watches.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if self?.attachedSheet == nil { self?.leave() } } })
        }
    }

    func leave() {
        guard isShown else { return }
        if anchor.isPanel { Self.shown?.leave(); Self.panel = nil } else { Self.shown = nil }
        if let monitor { NSEvent.removeMonitor(monitor) }
        watches.forEach(NotificationCenter.default.removeObserver)
        (monitor, watches) = (nil, [])
        // Gone at once: a sheet that opens in the same moment would hold up a slow end, and lie under it.
        owner?.removeChildWindow(self)
        if isKeyWindow { owner?.makeKey() }
        orderOut(nil)
        anchor.left()
        DispatchQueue.main.async { self.host.rootView = AnyView(EmptyView()) }
    }

    /// The page that it belongs to is gone.
    func leaveIfAlone() { if anchor.view?.window == nil { leave() } }

    /// As wide as its lines, and as tall as it may ever be: what is opened in it grows without the window, and where nothing is drawn a
    /// click goes through. Never off the screen. A right edge meets a right edge where there is no room to the right.
    private func fit(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let edge = min(room.maxX, place.width > 0 ? (owner?.frame.maxX ?? room.maxX) : room.maxX), air = MenuAir.size
        var x = place.minX
        if isAtEnd { x = place.maxX - 8 - size.width } else if x + size.width > edge { x = place.maxX - size.width }
        // Within its window, so that it is not taken for one of its own.
        x = min(max(x, room.minX, place.width > 0 ? (owner?.frame.minX ?? 0) + Self.margin : 0), room.maxX - size.width)
        let bottom = goesUp ? place.maxY + Self.gap : place.minY - Self.gap - most
        card = NSRect(x: x, y: goesUp ? bottom : bottom + most - size.height, width: size.width, height: size.height)
        let whole = NSRect(x: x - air, y: bottom - air, width: size.width + 2 * air, height: most + 2 * air)
        if frame != whole { setFrame(whole, display: true) }
    }

    private func takes(_ event: NSEvent) -> Bool {
        // What was opened from here comes first: a menu, or a question.
        if anchor.isPanel, attachedSheet != nil || Self.shown != nil { return false }
        if event.type == .keyDown, anchor.isPanel {
            guard event.keyCode == 53 else { return false }
            leave()
            return true
        }
        if event.type == .keyDown {
            switch event.keyCode {
            case 125: model.step(1)
            case 126: model.step(-1)
            case 36, 76, 49: model.choose()
            case 53: leave()
            default: return false
            }
            return true
        }
        if event.window === self, card.contains(NSEvent.mouseLocation) { return false }
        // A click on the button that opened it only closes it.
        let isOnButton = place.width > 0 && place.contains(NSEvent.mouseLocation)
        leave()
        return isOnButton
    }

    /// Follows the pointer also while another window has the keys.
    private final class Host: NSHostingView<AnyView> {
        var moved: (CGPoint?) -> Void = { _ in }
        private var area: NSTrackingArea?

        required init(rootView: AnyView) { super.init(rootView: rootView) }
        @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }

        override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let area { removeTrackingArea(area) }
            let new = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(new)
            area = new
        }

        override func mouseMoved(with event: NSEvent) { moved(place(event)) }
        override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); moved(place(event)) }
        override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); moved(nil) }

        private func place(_ event: NSEvent) -> CGPoint {
            let point = convert(event.locationInWindow, from: nil)
            return isFlipped ? point : CGPoint(x: point.x, y: bounds.height - point.y)
        }
    }
}
