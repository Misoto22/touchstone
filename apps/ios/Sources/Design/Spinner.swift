import MisotoMotion
import MisotoTheme
import SwiftUI

/// The mark of the app, drawn: three blades around an opening, as in a camera.
enum Blades {
    /// One of them in a circle of radius 1, its edge below the middle. The others are this one, turned by a third.
    static let one: Path = {
        // How far from the middle an edge lies, and how far from it the blade before ends.
        let edge = 0.48, gap = 0.28
        let circle = Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2))
        let below = Path(CGRect(x: -2, y: edge, width: 4, height: 4))
        let cut = Path(CGRect(x: -2, y: edge - gap, width: 4, height: 4)).applying(.init(rotationAngle: .pi * 2 / 3))
        return circle.intersection(below).subtracting(cut)
    }()

    /// - Parameter apart: How far each has moved out of its place, in parts of the radius.
    /// - Parameter shown: How many of them are there, and how much of the last.
    static func draw(in context: GraphicsContext, size: CGSize, turn: Double, apart: Double, shown: Double = 3, colour: Color) {
        let radius = min(size.width, size.height) / 2 * 0.86
        for blade in 0..<3 {
            var own = context
            own.translateBy(x: size.width / 2, y: size.height / 2)
            own.rotate(by: .radians(turn + Double(blade) * .pi * 2 / 3))
            own.scaleBy(x: radius, y: radius)
            own.translateBy(x: 0, y: apart)
            own.opacity = min(max(shown - Double(blade), 0), 1)
            own.fill(one, with: .color(colour))
        }
    }
}

/// Something is on its way. The blades close, turn by a third and open again.
///
/// The system moves them by itself. Drawn by the page they would have all of it put together again for each picture, and in a long
/// session every key would wait for that.
struct Spinner: View {
    var size: CGFloat = 26
    /// Nil: that of the app.
    var colour: Color?
    @ReduceMotion private var reduceMotion
    @Environment(\.self) private var environment
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        TurningBlades(size: size, colour: (colour ?? theme.accent).resolve(in: environment).cgColor, isStill: reduceMotion)
            .frame(width: size, height: size).accessibilityElement().accessibilityLabel(Text("Loading"))
    }
}

/// The blades as layers, each moved out of its place while all of them turn.
final class BladesLayer: CALayer {
    private static let pace = 1.15, steps = 48
    private var shown: (size: CGFloat, colour: CGColor, isStill: Bool)?

    func show(size: CGFloat, colour: CGColor, isStill: Bool) {
        guard shown?.size != size || shown?.colour != colour || shown?.isStill != isStill else { return }
        shown = (size, colour, isStill)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let radius = size / 2 * 0.86, all = CALayer(), shares = (0...Self.steps).map { Double($0) / Double(Self.steps) }
        all.position = CGPoint(x: size / 2, y: size / 2)
        for blade in 0..<3 {
            let angle = Double(blade) * .pi * 2 / 3, layer = CAShapeLayer()
            layer.path = Blades.one.applying(.init(scaleX: radius, y: radius).concatenating(.init(rotationAngle: angle))).cgPath
            layer.fillColor = colour
            if !isStill { layer.add(Self.moves("position", shares.map { CGPoint(x: 0.2 * sin($0 * .pi) * sin(angle) * radius, y: -0.2 * sin($0 * .pi) * cos(angle) * radius) }), forKey: "apart") }
            all.addSublayer(layer)
        }
        // Quick in the middle and at rest at both ends, so that it turns in steps.
        if !isStill { all.add(Self.moves("transform.rotation.z", shares.map { ($0 < 0.5 ? 8 * pow($0, 4) : 1 - pow(-2 * $0 + 2, 4) / 2) * .pi * 2 / 3 }), forKey: "turn") }
        sublayers = [all]
    }

    private static func moves(_ what: String, _ values: [Any]) -> CAAnimation {
        let moves = CAKeyframeAnimation(keyPath: what)
        (moves.values, moves.duration, moves.repeatCount, moves.isRemovedOnCompletion) = (values, pace, .infinity, false)
        // All that turn on a page turn together.
        moves.beginTime = (CACurrentMediaTime() / pace).rounded(.down) * pace
        return moves
    }
}

extension View {
    /// Pulled down it is read again. The blades come one by one with the finger, and turn until the answer is there.
    func refreshes(_ read: @escaping () async -> Void) -> some View { modifier(Refreshes(read: read)) }
}

private struct Refreshes: ViewModifier {
    var read: () async -> Void
    @State private var pulled: CGFloat = 0
    @State private var isReading = false
    @Environment(\.misotoTheme) private var theme

    private static let whole: CGFloat = 90

    func body(content: Content) -> some View {
        content
            .refreshable {
                isReading = true
                // Long enough to be seen as something that was done.
                async let least: ()? = try? Task.sleep(for: .milliseconds(700))
                await read()
                _ = await least
                withAnimation(Moves.news) { isReading = false }
            }
            .onScrollGeometryChange(for: CGFloat.self) { max(-($0.contentOffset.y + $0.contentInsets.top), 0).rounded() } action: { _, now in pulled = now }
            .overlay(alignment: .top) {
                Group {
                    if isReading { Spinner(size: 28).transition(.scale(scale: 0.4).combined(with: .opacity)) } else if pulled > 6 {
                        let share = min(pulled / Self.whole, 1)
                        Canvas { context, size in
                            Blades.draw(in: context, size: size, turn: (share - 1) * .pi * 2 / 3, apart: 0.25 * (1 - share), shown: share * 3, colour: theme.accent)
                        }
                        .frame(width: 28, height: 28)
                    }
                }
                .frame(height: 28).offset(y: max(min(pulled, 60) / 2 - 14, isReading ? 8 : -14)).allowsHitTesting(false)
            }
    }
}
