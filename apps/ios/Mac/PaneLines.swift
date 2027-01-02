import MisotoMotion
import MisotoTheme
import SwiftUI

/// What the pointer does to the lines between panes. The lines themselves are drawn by the panes; here only the one is, that is under the
/// pointer. Where several meet, all of them are held.
struct PaneLines: View {
    var lines: [PaneTree.Line]
    @State private var over: Set<[Int]> = []
    @State private var isHeld = false
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinesPad(lines: lines, over: $over, isHeld: $isHeld, desk: app.desk)
            ForEach(lines) { line in
                let isLit = over.contains(line.id), isAcross = line.axis == .across
                Rectangle().fill(theme.ink.opacity(isLit ? 0.28 : 0)).frame(width: isAcross ? isLit && isHeld ? 2 : 1 : nil, height: isAcross ? nil : isLit && isHeld ? 2 : 1)
                    .frame(width: line.rect.width, height: line.rect.height).animation(Moves.pointer(isLit), value: isLit)
                    .offset(x: line.rect.minX, y: line.rect.minY).allowsHitTesting(false)
                    .accessibilityElement().accessibilityLabel(isAcross ? Text("Width of the panes") : Text("Height of the panes")).accessibilityValue(Text(share(line), format: .percent.precision(.fractionLength(0))))
                    .accessibilityAdjustableAction { direction in withAnimation(Moves.room) { app.desk.share(of: line, share(line) + (direction == .increment ? 0.05 : -0.05)) } }
            }
        }
    }

    private func share(_ line: PaneTree.Line) -> Double { Double((line.at - line.start) / max(line.length, 1)) }
}

/// Takes the pointer near a line only, as the lines of AppKit do: also in a window that is not in front.
struct LinesPad: NSViewRepresentable {
    var lines: [PaneTree.Line]
    @Binding var over: Set<[Int]>
    @Binding var isHeld: Bool
    var desk: Panes

    func makeNSView(context _: Context) -> Pad { Pad() }

    func updateNSView(_ pad: Pad, context _: Context) {
        let isOther = pad.owner?.lines != lines
        pad.owner = self
        if isOther, !pad.isMoving { pad.window?.invalidateCursorRects(for: pad) }
    }

    final class Pad: NSView {
        var owner: LinesPad?
        private(set) var isMoving = false
        /// The lines that were taken, and how far from each. They stay under the pointer, also after one was held back at an end.
        private var taken: [(id: [Int], off: CGFloat)] = []
        /// Where the pointer was lately, which says how fast a line is let go.
        private var trail: [(at: TimeInterval, place: CGPoint)] = []
        private static let reach: CGFloat = 4.5, corner: CGFloat = 9, snap: CGFloat = 12

        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { near(convert(point, from: superview)).isEmpty ? nil : self }

        /// Those within reach. Where two kinds of them meet, it is enough to come near.
        private func near(_ place: CGPoint) -> [PaneTree.Line] {
            let all = owner?.lines ?? []
            func within(_ reach: CGFloat) -> [PaneTree.Line] { all.filter { $0.rect.insetBy(dx: -reach, dy: -reach).contains(place) } }
            let corner = within(Self.corner)
            return Set(corner.map(\.axis)).count > 1 ? corner : within(Self.reach)
        }

        private func cursor(_ lines: [PaneTree.Line]) -> NSCursor {
            Set(lines.map(\.axis)).count > 1 ? .frameResize(position: .bottomRight, directions: .all) : lines.first?.axis == .across ? .columnResize : .rowResize
        }

        override func resetCursorRects() {
            for line in owner?.lines ?? [] { addCursorRect(line.rect.insetBy(dx: -Self.reach, dy: -Self.reach).intersection(bounds), cursor: cursor([line])) }
        }

        override func updateTrackingAreas() {
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
            super.updateTrackingAreas()
        }

        override func mouseMoved(with event: NSEvent) {
            guard !isMoving else { return }
            // What lies over the desk has the pointer to itself.
            let found = near(convert(event.locationInWindow, from: nil)), ids = Set(found.map(\.id))
            if !found.isEmpty { cursor(found).set() }
            if owner?.over != ids { owner?.over = ids }
        }

        override func mouseExited(with _: NSEvent) { if !isMoving, owner?.over.isEmpty == false { owner?.over = [] } }

        override func mouseDown(with event: NSEvent) {
            let place = convert(event.locationInWindow, from: nil), found = near(place)
            if event.clickCount == 2 { return withAnimation(Moves.room) { found.forEach { owner?.desk.even($0) } } }
            taken = found.map { ($0.id, ($0.axis == .across ? place.x : place.y) - $0.at) }
            owner?.over = Set(taken.map(\.id))
        }

        override func mouseDragged(with event: NSEvent) {
            let place = convert(event.locationInWindow, from: nil)
            trail = trail.filter { event.timestamp - $0.at < 0.08 } + [(event.timestamp, place)]
            move(to: place)
        }

        /// Goes on for a little as it was thrown, and comes to rest where one mostly wants it.
        override func mouseUp(with event: NSEvent) {
            if isMoving, let first = trail.first, let last = trail.last, event.timestamp - last.at < 0.05, last.at - first.at > 0.01 {
                let on = 0.09 / (last.at - first.at), end = CGPoint(x: last.place.x + (last.place.x - first.place.x) * on, y: last.place.y + (last.place.y - first.place.y) * on)
                withAnimation(Moves.room) { move(to: end, isThrown: true) }
            } else if isMoving, let last = trail.last { withAnimation(Moves.choice) { move(to: last.place, isThrown: true) } }
            letGo()
        }

        func move(to place: CGPoint, isThrown: Bool = false) {
            guard let owner, !taken.isEmpty else { return }
            if !isMoving {
                isMoving = true
                owner.desk.hold(byHand: true)
                owner.isHeld = true
            }
            for (id, off) in taken {
                guard let line = owner.lines.first(where: { $0.id == id }) else { continue }
                let wanted = (line.axis == .across ? place.x : place.y) - off
                // Drawn to what one mostly wants, and to where a line stands beside it. It never jumps there: the nearer, the slower it goes.
                let others = owner.lines.filter { other in other.axis == line.axis && !taken.contains { $0.id == other.id } }.map(\.at)
                let stops = [1 / 3, 1 / 2, 2 / 3].map { line.start + line.length * $0 } + others
                let at = stops.min { abs($0 - wanted) < abs($1 - wanted) }.flatMap { stop in
                    let share = (wanted - stop) / Self.snap
                    return abs(share) < 1 ? isThrown ? stop : stop + Self.snap * share * abs(share) : nil
                } ?? wanted
                let held = min(max(at, line.range.lowerBound), line.range.upperBound)
                if abs(held - line.at) > 0.1 { owner.desk.share(of: line, Double((held - line.start) / line.length)) }
            }
        }

        func letGo() {
            (taken, trail) = ([], [])
            guard isMoving else { return }
            isMoving = false
            owner?.isHeld = false
            owner?.desk.letGo()
            window?.invalidateCursorRects(for: self)
        }
    }
}
