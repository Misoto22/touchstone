import MisotoMotion
import MisotoTheme
import SwiftUI

/// A session or a pane in the hand, and where it would land. The pointer is followed here and not by the system, which would not say where
/// something was let go outside of the window.
@MainActor @Observable
final class Carry {
    enum Thing: Equatable { case talk(TalkKey), pane(Int) }

    private(set) var thing: Thing?
    private(set) var spot: PaneTree.Spot?
    /// What it would take of the desk.
    private(set) var plate: CGRect?
    /// The pane that was moved last, which lies over the others on its way.
    private(set) var last: Int?
    /// The desk.
    @ObservationIgnored weak var ground: NSView?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var chip: NSPanel?
    /// Where it was taken, and goes back to.
    @ObservationIgnored private var home = NSPoint.zero
    /// At the outer side of the desk it goes along all of it.
    private static let edge: CGFloat = 20

    func take(_ thing: Thing, name: Text, symbol: String, in app: AppModel) {
        guard self.thing == nil else { return }
        self.thing = thing
        show(name, symbol, isDark: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self, weak app] event in
            let isOurs = MainActor.assumeIsolated { () -> Bool in
                guard let self, let app else { return false }
                if event.type == .keyDown {
                    if event.keyCode == 53 { self.leave() }
                    return true
                }
                let place = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
                if event.type == .leftMouseDragged { self.move(to: place, app) } else { self.letGo(at: place, app) }
                return false
            }
            return isOurs ? nil : event
        }
    }

    private func move(to place: NSPoint, _ app: AppModel) {
        chip?.setFrameOrigin(NSPoint(x: place.x + 10, y: place.y - (chip?.frame.height ?? 0) - 6))
        let found = desk(at: place).flatMap { self.place($0, app) }
        if found?.0 != spot {
            spot = found?.0
            withAnimation(Moves.choice) { plate = found?.1 }
        }
    }

    /// Where in the desk that is. Nil where another window lies over it.
    private func desk(at place: NSPoint) -> CGPoint? {
        guard let ground, let window = ground.window, front(at: place) === window else { return nil }
        let inside = ground.convert(window.convertPoint(fromScreen: place), from: nil)
        return ground.bounds.contains(inside) ? inside : nil
    }

    private func front(at place: NSPoint) -> NSWindow? {
        let number = NSWindow.windowNumber(at: place, belowWindowWithWindowNumber: chip?.windowNumber ?? 0)
        return NSApp.windows.first { $0.windowNumber == number }
    }

    /// What it would do there, and what it would take.
    private func place(_ place: CGPoint, _ app: AppModel) -> (PaneTree.Spot, CGRect)? {
        guard let thing, let size = ground?.bounds.size else { return nil }
        let desk = app.desk, id = switch thing {
        case .pane(let id): id
        // One that is open already is moved.
        case .talk(let key): app.own[key] == nil ? app.way(showing: .session(key))?.pane ?? .max : .max
        }
        let frames = desk.frames(in: size, front: app.side)
        guard let (under, frame) = frames.first(where: { $0.value.contains(place) }) else { return nil }
        let isLayered = desk.whole != nil || desk.isFolded
        var all: [PaneTree.Spot] = []
        if !isLayered, desk.pane(under)?.isEmpty != true {
            let x = (place.x - frame.minX) / frame.width, y = (place.y - frame.minY) / frame.height
            let outer: [(PaneTree.Edge, CGFloat)] = [(.left, place.x), (.right, size.width - place.x), (.up, place.y), (.down, size.height - place.y)]
            if desk.tree.count > 1, let side = outer.min(by: { $0.1 < $1.1 }), side.1 < Self.edge { all.append(.edge(side.0)) }
            let inner: [(PaneTree.Edge, CGFloat)] = [(.left, x), (.right, 1 - x), (.up, y), (.down, 1 - y)]
            if abs(x - 0.5) > 0.18 || abs(y - 0.5) > 0.18, let half = inner.min(by: { $0.1 < $1.1 }) { all.append(.beside(under, half.0)) }
        }
        all.append(.on(under))
        for spot in all {
            guard let tree = desk.tree.putting(id, spot), isLayered || tree.fits(size) || !desk.tree.fits(size) else { continue }
            return (spot, isLayered ? frame : tree.frames(in: CGRect(origin: .zero, size: size))[id] ?? frame)
        }
        return nil
    }

    private func letGo(at place: NSPoint, _ app: AppModel) {
        let (thing, spot, isOutside) = (thing, spot, front(at: place) == nil)
        leave(for: spot == nil ? isOutside ? place : nil : plate.flatMap(middle))
        guard let thing else { return }
        if let spot {
            switch thing {
            case .pane(let id):
                last = id
                app.move(id, to: spot)
            case .talk(let key):
                app.put(key, spot)
                last = app.side.pane
            }
        } else if isOutside {
            let key: TalkKey? = switch thing { case .talk(let key): app.own[key] == nil ? key : nil; case .pane(let id): app.session(in: Way(pane: id)) }
            guard let key else { return }
            app.desk.opensAt = place
            app.open(apart: key)
        }
    }

    /// On the screen.
    private func middle(of plate: CGRect) -> NSPoint? {
        guard let ground, let window = ground.window else { return nil }
        return window.convertPoint(toScreen: ground.convert(NSPoint(x: plate.midX, y: plate.midY), to: nil))
    }

    /// It goes into the place that it takes, or back to where it was.
    private func leave(for end: NSPoint? = nil) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let chip {
            let goal = end.map { NSPoint(x: $0.x - chip.frame.width / 2, y: $0.y - chip.frame.height / 2) } ?? home
            NSAnimationContext.runAnimationGroup { context in
                (context.duration, context.timingFunction) = (end == nil ? 0.28 : 0.18, CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1))
                chip.animator().setFrameOrigin(goal)
                chip.animator().alphaValue = 0
            } completionHandler: { MainActor.assumeIsolated { chip.orderOut(nil) } }
        }
        (monitor, chip, thing, spot) = (nil, nil, nil, nil)
        withAnimation(Moves.pointer(false)) { plate = nil }
    }

    private func show(_ name: Text, _ symbol: String, isDark: Bool) {
        let host = NSHostingView(rootView: Chip(name: name, symbol: symbol).misotoTheme(.touchstone).environment(\.colorScheme, isDark ? .dark : .light))
        let panel = NSPanel(contentRect: NSRect(origin: NSEvent.mouseLocation, size: host.fittingSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        (panel.contentView, panel.isOpaque, panel.backgroundColor, panel.hasShadow, panel.level, panel.ignoresMouseEvents, panel.isReleasedWhenClosed) = (host, false, .clear, false, .popUpMenu, true, false)
        panel.setFrameOrigin(NSPoint(x: NSEvent.mouseLocation.x + 10, y: NSEvent.mouseLocation.y - host.fittingSize.height - 6))
        home = panel.frame.origin
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
        chip = panel
    }

    private struct Chip: View {
        var name: Text
        var symbol: String
        @Environment(\.misotoTheme) private var theme

        var body: some View {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(theme.secondaryInk)
                name.foregroundStyle(theme.ink).lineLimit(1).frame(maxWidth: 220).fixedSize()
            }
            .font(.app(.subheadline)).padding(.horizontal, 12).frame(height: 34).floats(in: .rect(cornerRadius: Ground.corner, style: .continuous)).padding(16)
        }
    }
}

extension View {
    /// Can be taken from a list, and put anywhere on the desk or outside of it.
    func carries(_ talk: Talk) -> some View { modifier(Carries(key: talk.key)) }
}

struct Carries: ViewModifier {
    var key: TalkKey?
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            DragGesture(minimumDistance: 6).onChanged { _ in
                guard let key, let talk = app.talks.value?.sessions.first(where: { $0.key == key }) else { return }
                app.desk.carry.take(.talk(key), name: Text(verbatim: talk.name), symbol: talk.symbol, in: app)
            }, isEnabled: key != nil)
    }
}

extension Talk { var symbol: String { kind.map { SessionKindLook($0).symbol } ?? "bubble.left" } }

/// The place that it would take.
struct Landing: View {
    var carry: Carry
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        if let plate = carry.plate {
            let shape = RoundedRectangle(cornerRadius: Ground.radius, style: .continuous), frame = plate.insetBy(dx: 6, dy: 6)
            shape.fill(Hue.blue.tint.ink.opacity(0.14)).overlay { shape.strokeBorder(Hue.blue.tint.ink.opacity(0.7), lineWidth: 1.5) }
                .overlay { word.font(.app(.subheadline, .medium)).foregroundStyle(Hue.blue.words).padding(.horizontal, 12).frame(height: 30).background(Ground.panel, in: .capsule).fixedSize() }
                .frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
                .allowsHitTesting(false).transition(.opacity.combined(with: .scale(scale: 0.97)))
        }
    }

    private var word: Text {
        if case .on = carry.spot, case .pane = carry.thing { Text("Swap") } else if case .talk = carry.thing { Text("Open here") } else { Text("Move here") }
    }
}
