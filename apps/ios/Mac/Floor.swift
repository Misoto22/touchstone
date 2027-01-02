import MisotoTheme
import SwiftUI

// The sidebar and the panes are laid by AppKit and not by SwiftUI, which would work out the whole window again for each picture in which
// an edge moves. What moves by itself is moved by Core Animation, outside of this app, and goes on evenly while a page is laid out.

/// The window below its layers: the sidebar, and the field with the panes.
struct Floor: NSViewRepresentable {
    var tiles: Namespace.ID
    var hidesSide: Bool
    var phase: ScenePhase
    @Environment(AppModel.self) private var app
    @Environment(Panel.self) private var panel

    func makeNSView(context _: Context) -> Whole { Whole(app, panel, tiles, hidesSide: hidesSide) }

    func updateNSView(_ whole: Whole, context _: Context) {
        if whole.hidesSide != hidesSide {
            whole.hidesSide = hidesSide
            whole.laysAgain()
        }
        if whole.field.phase != phase {
            whole.field.phase = phase
            whole.field.laysAgain()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView _: Whole, context _: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions(by: CGSize(width: 1180, height: 820)) }

    final class Whole: NSView {
        let field: PaneField
        var hidesSide: Bool
        private let desk: Panes
        private let side: NSView, grip = GripPad(.across)
        private var hid: Bool?

        init(_ app: AppModel, _ panel: Panel, _ tiles: Namespace.ID, hidesSide: Bool) {
            (desk, self.hidesSide) = (app.desk, hidesSide)
            field = PaneField(app, panel, tiles)
            side = PaneHost(Sidebar(), app, panel)
            super.init(frame: .zero)
            (wantsLayer, clipsToBounds) = (true, true)
            [field, side, grip].forEach(addSubview)
            var from: CGFloat = 0
            grip.takes = { [desk] in
                from = desk.side
                desk.hold(byHand: true)
            }
            grip.moves = { [desk] by in
                // At an end it still gives way a little.
                let wanted = from + by, held = min(max(wanted, Sidebar.least), Sidebar.most), over = wanted - held
                desk.side = held + (over < 0 ? -1 : 1) * 14 * (1 - exp(-abs(over) / 60))
            }
            grip.leaves = { [desk, weak self] by in
                desk.side = min(max(desk.side, Sidebar.least), Sidebar.most)
                self?.glidesNext = true
                desk.letGo()
                desk.keepSide()
                // Pushed in much further than it can become, it is put away.
                if from + by < Sidebar.least / 2 { UserDefaults.standard.set(true, forKey: Sidebar.hidden) }
            }
            grip.evens = { [desk, weak self] in
                desk.side = Sidebar.width
                desk.keepSide()
                self?.glidesNext = true
            }
            grip.setAccessibilityLabel(String(localized: "Width of the sidebar"))
        }

        @available(*, unavailable) required init?(coder _: NSCoder) { nil }
        override var isFlipped: Bool { true }
        private var glidesNext = false

        override func layout() {
            super.layout()
            let width = withObservationTracking { desk.side } onChange: { [weak self] in MainActor.assumeIsolated { self?.laysAgain() } }
            let taken = hidesSide ? 0 : width, turns = hid != nil && hid != hidesSide || glidesNext
            glidesNext = false
            if turns { side.isHidden = false }
            side.place(CGRect(x: hidesSide ? -width : 0, y: 0, width: width, height: bounds.height), glides: turns)
            field.clearsSigns = hidesSide
            field.place(CGRect(x: taken, y: 0, width: max(bounds.width - taken, 0), height: bounds.height), glides: turns)
            field.needsLayout = true
            grip.frame = CGRect(x: taken - GripPad.reach, y: 0, width: GripPad.reach * 2, height: bounds.height)
            grip.isHidden = hidesSide
            hid = hidesSide
            if hidesSide {
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(450))
                    if let self, self.hidesSide { self.side.isHidden = true }
                }
            }
        }

        override func viewWillStartLiveResize() { super.viewWillStartLiveResize(); desk.hold(byHand: true) }
        override func viewDidEndLiveResize() { super.viewDidEndLiveResize(); desk.letGo() }
    }
}

/// The panes, each where the tree of the desk wants it.
final class PaneField: NSView {
    var phase = ScenePhase.active
    /// The buttons of the window lie over the first head.
    var clearsSigns = false
    private let app: AppModel, panel: Panel, tiles: Namespace.ID, over: OverField
    private var boxes: [Int: PaneBox] = [:]
    private var last: (size: CGSize, isFolded: Bool)?

    init(_ app: AppModel, _ panel: Panel, _ tiles: Namespace.ID) {
        (self.app, self.panel, self.tiles) = (app, panel, tiles)
        over = OverField(OverPanes(), app, panel)
        super.init(frame: .zero)
        (wantsLayer, clipsToBounds) = (true, true)
        addSubview(over)
        app.desk.carry.ground = self
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { nil }
    override var isFlipped: Bool { true }
    /// Else the window asks everything in the pages whether it can be dragged there, again for each picture in which something moves.
    override var isOpaque: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor(Ground.paper).cgColor }

    /// What the places of the panes follow from.
    private struct Wish {
        var panes: [(pane: Pane, frame: CGRect, page: CGSize, signs: CGFloat, isShown: Bool)]
        var isFolded: Bool
        var carried: Int?
    }

    private func wish() -> Wish {
        let desk = app.desk, size = bounds.size, frames = desk.frames(in: size, front: app.side)
        return Wish(
            panes: desk.open.map { pane in
                let frame = frames[pane.id] ?? pane.frame
                return (pane, frame, pane.laid ?? Panes.page(in: frame), boxes[pane.id]?.around.signs ?? 0, frames[pane.id] != nil)
            }, isFolded: desk.isFolded(in: size), carried: desk.carry.last)
    }

    override func layout() {
        super.layout()
        guard bounds.width > 0 else { return }
        app.desk.size = bounds.size
        // The boxes first, since what they say of themselves is followed as well.
        for pane in app.desk.open where boxes[pane.id]?.pane !== pane {
            boxes[pane.id]?.leave()
            let box = PaneBox(pane, app, panel, tiles)
            boxes[pane.id] = box
            addSubview(box, positioned: .below, relativeTo: over)
        }
        let wish = withObservationTracking { self.wish() } onChange: { [weak self] in MainActor.assumeIsolated { self?.laysAgain() } }
        for (id, box) in boxes where !wish.panes.contains(where: { $0.pane === box.pane }) {
            box.leave()
            boxes[id] = nil
        }
        let isSame = last.map { $0.size == bounds.size || $0.isFolded != wish.isFolded } ?? false, glides = isSame && !app.desk.isHeld && window != nil
        for (pane, frame, page, signs, isShown) in wish.panes {
            guard let box = boxes[pane.id] else { continue }
            let around = box.around, state = isShown ? phase : .background, isAtTop = frame.minY == 0
            around.take(state, isFolded: wish.isFolded, isAtTop: isAtTop)
            box.layer?.zPosition = isShown ? wish.carried == pane.id ? 2 : 1 : 0
            box.lay(in: frame, page: page, signs: signs, clears: clearsSigns && frame.minX == 0 && isAtTop ? PaneHead.signs : 0, glides: glides)
            box.show(isShown, glides: glides)
        }
        over.layer?.zPosition = 3
        over.frame = bounds
        last = (bounds.size, wish.isFolded)
    }
}

/// One pane with its head over its page, and the lines at its sides, which move with it.
final class PaneBox: NSView {
    let pane: Pane, around = PaneAround()
    private let page: PaneHost<PanePage>, name: PaneHost<PaneName>, signs: PaneHost<PaneSigns>
    private let head = PaneFill(Ground.paper), across = PaneFill(Theme.touchstone.hairline), down = PaneFill(Theme.touchstone.hairline)
    private var isShown = true
    private var isLaid = false

    init(_ pane: Pane, _ app: AppModel, _ panel: Panel, _ tiles: Namespace.ID) {
        self.pane = pane
        page = PaneHost(PanePage(pane: pane, tiles: tiles), app, panel, around)
        name = PaneHost(PaneName(pane: pane, around: around), app, panel, around)
        signs = PaneHost(PaneSigns(pane: pane, around: around), app, panel, around)
        super.init(frame: .zero)
        (wantsLayer, clipsToBounds) = (true, true)
        // A page paints up into the bar of the window, which is where the head is.
        [page, head, name, signs, across, down].forEach(addSubview)
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor(Ground.paper).cgColor }

    func lay(in frame: CGRect, page size: CGSize, signs wide: CGFloat, clears: CGFloat, glides: Bool) {
        let tall = Panes.head(at: frame), isNew = !isLaid && !pane.isThere
        if isNew { self.frame = pane.comesFrom.sliver(of: frame) }
        place(frame, glides: glides || isNew)
        head.frame = CGRect(x: 0, y: 0, width: frame.width, height: tall)
        name.place(CGRect(x: clears, y: 0, width: max(frame.width - clears - wide, 0), height: tall), glides: glides)
        signs.place(CGRect(x: frame.width - wide, y: 0, width: wide, height: tall), glides: glides && isLaid && signs.frame.width > 0)
        let before = page.frame.width
        page.place(CGRect(x: 0, y: tall, width: size.width, height: size.height), glides: false)
        if isLaid, before > 0, abs(before - size.width) > 0.5 { page.settle(from: before, column: column) }
        across.frame = CGRect(x: 0, y: 0, width: frame.width, height: frame.minY > 0 ? 1 : 0)
        down.frame = CGRect(x: 0, y: 0, width: frame.minX > 0 ? 1 : 0, height: frame.height)
        (isLaid, pane.isThere) = (true, true)
    }

    /// How wide the words of the page in front become at most. They stand in the middle of it.
    private var column: CGFloat {
        switch pane.bars.front(at: nil)?.place {
        case .session: 760
        case .changes, .files, .file: .infinity
        default: 880
        }
    }

    /// One behind the others, or behind the one that fills the desk, stays as it was.
    func show(_ isShown: Bool, glides: Bool) {
        guard self.isShown != isShown else { return }
        self.isShown = isShown
        if isShown { isHidden = false }
        fade(to: isShown ? 1 : 0, glides: glides) { [weak self] in if self?.isShown == false { self?.isHidden = true } }
    }

    /// It was closed. The others take its room while it is going.
    func leave() {
        layer?.zPosition = -1
        fade(to: 0, glides: true) { [weak self] in self?.removeFromSuperview() }
    }

    private func fade(to clear: CGFloat, glides: Bool, then done: @escaping @MainActor () -> Void) {
        guard glides else {
            alphaValue = clear
            return done()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            animator().alphaValue = clear
        } completionHandler: { MainActor.assumeIsolated(done) }
    }
}

/// What a pane tells those who draw it.
@MainActor @Observable
final class PaneAround {
    private(set) var phase = ScenePhase.active
    private(set) var isFolded = false
    /// It lies in the bar of the window.
    private(set) var isAtTop = true
    @ObservationIgnored private var isTold = false
    /// How wide the buttons of its head are.
    var signs: CGFloat = 0

    /// Called while the window is laid out, where SwiftUI does not hear of a change. Only the first one is there at once.
    func take(_ phase: ScenePhase, isFolded: Bool, isAtTop: Bool) {
        guard isTold else {
            (self.phase, self.isFolded, self.isAtTop, isTold) = (phase, isFolded, isAtTop, true)
            return
        }
        guard self.phase != phase || self.isFolded != isFolded || self.isAtTop != isAtTop else { return }
        DispatchQueue.main.async { [self] in
            if self.phase != phase { self.phase = phase }
            if self.isFolded != isFolded { self.isFolded = isFolded }
            if self.isAtTop != isAtTop { self.isAtTop = isAtTop }
        }
    }
}

extension PaneTree.Edge {
    /// Nothing of it yet, at the side that it comes from.
    fileprivate func sliver(of frame: CGRect) -> CGRect {
        switch self {
        case .left: CGRect(x: frame.minX, y: frame.minY, width: 0, height: frame.height)
        case .right: CGRect(x: frame.maxX, y: frame.minY, width: 0, height: frame.height)
        case .up: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 0)
        case .down: CGRect(x: frame.minX, y: frame.maxY, width: frame.width, height: 0)
        }
    }
}

/// A plain colour, also in the dark.
private final class PaneFill: NSView {
    private let colour: Color

    init(_ colour: Color) {
        self.colour = colour
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { nil }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor(colour).cgColor }
}

extension NSView {
    /// Said while the window is laid out, it would be forgotten: then it is said once more afterwards.
    fileprivate func laysAgain() {
        needsLayout = true
        DispatchQueue.main.async { [weak self] in self?.needsLayout = true }
    }

    /// Puts it there. Gliding, it comes from where it was: what is on its way already goes on from where it is, and as fast.
    func place(_ frame: CGRect, glides: Bool) {
        guard self.frame != frame else { return }
        let before = (place: layer?.position ?? .zero, size: layer?.bounds.size ?? .zero)
        self.frame = frame
        guard glides, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer else { return }
        let way = CGSize(width: before.place.x - layer.position.x, height: before.place.y - layer.position.y), more = CGSize(width: before.size.width - layer.bounds.width, height: before.size.height - layer.bounds.height)
        if way != .zero { layer.glide("position", from: NSValue(point: NSPoint(x: way.width, y: way.height)), to: NSValue(point: .zero)) }
        if more != .zero { layer.glide("bounds.size", from: NSValue(size: more), to: NSValue(size: .zero)) }
    }

    /// A page got another width. Its words go from where they stood to where they stand now. Where their lines break anew, the new ones
    /// melt into the old, or come out of a lighter grey where the two would stand beside each other.
    fileprivate func settle(from before: CGFloat, column: CGFloat) {
        guard let layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        func left(_ width: CGFloat) -> CGFloat { max(width - column, 0) / 2 }
        let way = left(before) - left(frame.width), breaks = min(before, column) != min(frame.width, column)
        if abs(way) > 0.5 { layer.glide("position", from: NSValue(point: NSPoint(x: way, y: 0)), to: NSValue(point: .zero)) }
        guard breaks else { return }
        if abs(way) > 0.5 {
            let comes = CABasicAnimation(keyPath: "opacity")
            (comes.fromValue, comes.duration, comes.timingFunction) = (0.35, 0.2, CAMediaTimingFunction(name: .easeOut))
            layer.add(comes, forKey: "comes")
        } else {
            let melt = CATransition()
            (melt.type, melt.duration, melt.timingFunction) = (.fade, 0.16, CAMediaTimingFunction(name: .easeOut))
            layer.add(melt, forKey: "melt")
        }
    }
}

extension CALayer {
    /// The spring of `Moves.room`, added to those that are under way.
    fileprivate func glide(_ what: String, from: NSValue, to: NSValue) {
        let spring = CASpringAnimation(perceptualDuration: 0.32, bounce: 0.06)
        (spring.keyPath, spring.isAdditive, spring.fromValue, spring.toValue, spring.duration) = (what, true, from, to, spring.settlingDuration)
        spring.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 144, preferred: 120)
        add(spring, forKey: nil)
    }
}

/// What lies over the panes: the lines between them, and where something that is carried would land.
private struct OverPanes: View {
    @Environment(AppModel.self) private var app
    @State private var size = CGSize.zero

    var body: some View {
        let desk = app.desk
        ZStack(alignment: .topLeading) {
            if desk.whole == nil, !desk.isFolded(in: size) { PaneLines(lines: desk.tree.lines(in: CGRect(origin: .zero, size: size))) }
            Landing(carry: desk.carry)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
    }
}

/// Takes the pointer at the lines only, and leaves the rest to the pages.
private final class OverField: NSView {
    private let host: PaneHost<OverPanes>

    init(_ over: OverPanes, _ app: AppModel, _ panel: Panel) {
        host = PaneHost(over, app, panel)
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(host)
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func layout() { super.layout(); host.frame = bounds }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) as? LinesPad.Pad }
}
