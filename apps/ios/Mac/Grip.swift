import MisotoTheme
import SwiftUI

/// The edge between two parts of a page, which can be moved. Two clicks put it back to where it usually is.
struct Grip: NSViewRepresentable {
    @Binding var width: Double
    var range: ClosedRange<Double>
    var usual: Double
    /// The part that gets wider lies to the right of it.
    var isBefore = false

    func makeNSView(context _: Context) -> GripPad { GripPad(.across) }

    func updateNSView(_ pad: GripPad, context: Context) {
        let keep = context.coordinator
        pad.takes = { keep.from = width }
        pad.moves = { by in width = min(max(keep.from + (isBefore ? -by : by), range.lowerBound), range.upperBound) }
        pad.evens = { withAnimation(Moves.room) { width = usual } }
    }

    func makeCoordinator() -> Keep { Keep() }
    final class Keep { var from = 0.0 }
}

extension View {
    /// This part can be made wider and narrower at its edge.
    func gripped(at edge: HorizontalEdge, width: Binding<Double>, in range: ClosedRange<Double>, usual: Double) -> some View {
        overlay(alignment: edge == .leading ? .leading : .trailing) {
            Grip(width: width, range: range, usual: usual, isBefore: edge == .leading).frame(width: GripPad.reach * 2).offset(x: edge == .leading ? -GripPad.reach : GripPad.reach)
        }
    }
}

/// Takes the pointer near an edge, also in a window that is not in front.
final class GripPad: NSView {
    static let reach: CGFloat = 4.5
    var takes: () -> Void = {}
    /// How far from where it was taken.
    var moves: (CGFloat) -> Void = { _ in }
    var leaves: (CGFloat) -> Void = { _ in }
    var evens: () -> Void = {}
    private let axis: PaneTree.Axis, line = CALayer()
    private var from: CGFloat?
    private var isMoved = false

    init(_ axis: PaneTree.Axis) {
        self.axis = axis
        super.init(frame: .zero)
        wantsLayer = true
        line.opacity = 0
        layer?.addSublayer(line)
        setAccessibilityElement(true)
        setAccessibilityRole(.splitter)
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { nil }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
    private var cursor: NSCursor { axis == .across ? .columnResize : .rowResize }
    override func resetCursorRects() { addCursorRect(bounds, cursor: cursor) }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        line.frame = axis == .across ? CGRect(x: bounds.midX - 1, y: 0, width: 2, height: bounds.height) : CGRect(x: 0, y: bounds.midY - 1, width: bounds.width, height: 2)
        effectiveAppearance.performAsCurrentDrawingAppearance { line.backgroundColor = NSColor(Theme.touchstone.ink.opacity(0.28)).cgColor }
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        super.updateTrackingAreas()
    }

    override func mouseEntered(with _: NSEvent) { line.opacity = 1 }
    override func mouseExited(with _: NSEvent) { if from == nil { line.opacity = 0 } }

    private func at(_ event: NSEvent) -> CGFloat { axis == .across ? event.locationInWindow.x : -event.locationInWindow.y }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { return evens() }
        (from, isMoved) = (at(event), false)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let from else { return }
        if !isMoved {
            isMoved = true
            takes()
        }
        moves(at(event) - from)
    }

    override func mouseUp(with event: NSEvent) {
        if let from, isMoved { leaves(at(event) - from) }
        from = nil
        if !bounds.contains(convert(event.locationInWindow, from: nil)) { line.opacity = 0 }
    }
}
