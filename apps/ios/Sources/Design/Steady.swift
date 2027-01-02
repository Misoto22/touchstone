import MisotoMotion
import QuartzCore
import SwiftUI

// What moves for minutes. SwiftUI makes each picture of it on the main thread, and with sixty jobs that is most of the thread.
// Core Animation is told once and goes on by itself. `LayerHost` is made for each system in its `Platform.swift`.

/// Something is at work: an arc that goes round.
struct AtWork: View {
    var colour: Color
    var size: CGFloat = 13
    @Environment(\.self) private var around
    @Environment(\.displayScale) private var scale
    @ReduceMotion private var reduceMotion

    var body: some View {
        LayerHost(make: ArcLayer.init) { $0.show(colour.resolve(in: around).cgColor, scale: scale, isStill: reduceMotion) }
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// A tint that grows from the left: from where it is now to where it will be at a known time, or by steps where nobody knows when.
struct Growing: View {
    var colour: Color
    var share: Double
    /// Where it gets to, and in how many seconds.
    var goal: Double?
    var seconds: Double = 0
    /// While this is the same, it is the same way, and is not begun anew.
    var way: String
    @Environment(\.self) private var around
    @ReduceMotion private var reduceMotion

    var body: some View {
        LayerHost(make: FillLayer.init) { $0.show(colour.resolve(in: around).cgColor, share: share, goal: reduceMotion ? nil : goal, seconds: seconds, way: way) }.accessibilityHidden(true)
    }
}

final class ArcLayer: CAShapeLayer {
    override func layoutSublayers() {
        super.layoutSublayers()
        path = CGPath(ellipseIn: bounds.insetBy(dx: 1.5, dy: 1.5), transform: nil)
    }

    func show(_ colour: CGColor, scale: CGFloat, isStill: Bool) {
        (strokeColor, fillColor, lineWidth, lineCap, strokeEnd, contentsScale) = (colour, nil, 2, .round, 0.72, scale)
        setNeedsLayout()
        guard !isStill else { return removeAllAnimations() }
        guard animation(forKey: "turn") == nil else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        (turn.byValue, turn.duration, turn.repeatCount, turn.isRemovedOnCompletion) = (Double.pi * 2, 1.1, .infinity, false)
        add(turn, forKey: "turn")
    }
}

final class FillLayer: CALayer {
    private let fill = CALayer()
    private var way = "", share = -1.0

    override func layoutSublayers() {
        super.layoutSublayers()
        if fill.superlayer == nil { fill.anchorPoint = CGPoint(x: 0, y: 0.5); addSublayer(fill) }
        quietly { (fill.bounds, fill.position) = (CGRect(origin: .zero, size: bounds.size), CGPoint(x: 0, y: bounds.midY)) }
    }

    func show(_ colour: CGColor, share: Double, goal: Double?, seconds: Double, way: String) {
        quietly { fill.backgroundColor = colour }
        guard way != self.way || (goal == nil && share != self.share) else { return }
        let from = way == self.way ? self.share : share, isFirst = self.share < 0
        (self.way, self.share) = (way, share)
        quietly { fill.transform = CATransform3DMakeScale(goal ?? share, 1, 1) }
        guard goal != nil || !isFirst else { return }
        let grow = CABasicAnimation(keyPath: "transform.scale.x")
        (grow.fromValue, grow.toValue, grow.duration, grow.isRemovedOnCompletion) = (from, goal ?? share, goal == nil ? 0.6 : max(seconds, 0.1), goal == nil)
        grow.timingFunction = CAMediaTimingFunction(name: goal == nil ? .easeOut : .linear)
        fill.add(grow, forKey: "grow")
    }
}

/// Light that runs once along each of some lines.
final class LightLayer: CALayer {
    private static let takes = 0.9

    func run(along paths: [CGPath], _ colour: CGColor) {
        for path in paths {
            for (length, width, strength) in [(0.34, 6.0, 0.18), (0.22, 2.5, 1.0)] {
                let light = CAShapeLayer()
                (light.path, light.strokeColor, light.fillColor, light.lineWidth, light.lineCap) = (path, colour.copy(alpha: strength), nil, width, .round)
                (light.strokeStart, light.strokeEnd) = (1, 1)
                addSublayer(light)
                let head = CAKeyframeAnimation(keyPath: "strokeEnd"), tail = CAKeyframeAnimation(keyPath: "strokeStart"), both = CAAnimationGroup()
                (head.values, head.keyTimes) = ([0, 1, 1], [0, 0.75, 1])
                (tail.values, tail.keyTimes) = ([0, 0, 1], [0, NSNumber(value: length * 0.75), 1])
                (both.animations, both.duration) = ([head, tail], Self.takes * 1.25)
                CATransaction.begin()
                CATransaction.setCompletionBlock { light.removeFromSuperlayer() }
                // With both ends at the end of the line there is nothing to see before and after.
                light.add(both, forKey: "run")
                CATransaction.commit()
            }
        }
    }
}

/// Without the short animation that a layer gives each of its changes.
private func quietly(_ change: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    change()
    CATransaction.commit()
}
