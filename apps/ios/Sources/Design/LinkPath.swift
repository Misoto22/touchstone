import MisotoMotion
import MisotoTheme
import SwiftUI

/// The way from this device to the computer, and where it ends.
struct LinkPath: View {
    struct Stop: Identifiable {
        var name: Text
        var symbol: String
        var state: State
        var id: String { symbol }
    }

    enum State { case well, lost, unknown }

    var stops: [Stop]
    private static let disc: CGFloat = 52
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(stops.enumerated()), id: \.element.id) { at, stop in
                if at > 0 { Stretch(state: stretch(before: at)).frame(height: Self.disc).frame(maxWidth: .infinity) }
                VStack(spacing: 10) {
                    sign(stop)
                    stop.name.font(.app(.footnote, .medium)).foregroundStyle(stop.state == .unknown ? theme.secondaryInk : theme.ink).multilineTextAlignment(.center).fixedSize()
                }
                .frame(width: Self.disc)
            }
        }
        .padding(.horizontal, 24).frame(maxWidth: 340)
        .accessibilityHidden(true)
    }

    private func sign(_ stop: Stop) -> some View {
        Image(systemName: stop.symbol).font(.system(size: 20, weight: .regular)).foregroundStyle(stop.state == .unknown ? theme.secondaryInk.opacity(0.7) : theme.ink)
            .frame(width: Self.disc, height: Self.disc)
            .background(theme.colors.surface, in: .circle)
            .overlay { Circle().strokeBorder(stop.state == .lost ? Hue.amber.tint.ink : theme.hairline, lineWidth: stop.state == .lost ? 1.5 : 1) }
            .overlay(alignment: .bottomTrailing) {
                if stop.state != .unknown {
                    Image(systemName: stop.state == .well ? "checkmark" : "exclamationmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 18, height: 18).background((stop.state == .well ? Hue.green : .amber).tint.ink, in: .circle)
                        .overlay { Circle().stroke(theme.paper, lineWidth: 2) }.offset(x: 2, y: 2).transition(.scale.combined(with: .opacity))
                }
            }
    }

    /// Tried where what is before it is well and what is behind it is not.
    private func stretch(before at: Int) -> State { stops[at].state == .well ? .well : stops[at - 1].state == .well ? .lost : .unknown }
}

/// A line between two of them. Where it is tried again and again, something sets out and does not arrive.
private struct Stretch: View {
    var state: LinkPath.State
    @State private var isInSight = true
    @ReduceMotion private var reduceMotion
    @Environment(\.misotoTheme) private var theme

    private static let pace = 1.8, gap: CGFloat = 6

    var body: some View {
        TimelineView(.animation(paused: state != .lost || reduceMotion || !isInSight)) { moment in
            Canvas { context, size in
                let middle = size.height / 2, from = Self.gap, to = size.width - Self.gap
                guard to > from else { return }
                func line(_ start: CGFloat, _ end: CGFloat) -> Path { Path { $0.move(to: CGPoint(x: start, y: middle)); $0.addLine(to: CGPoint(x: end, y: middle)) } }
                if state == .well { return context.stroke(line(from, to), with: .color(Hue.green.tint.ink), style: StrokeStyle(lineWidth: 2, lineCap: .round)) }
                context.stroke(line(from, to), with: .color(theme.secondaryInk.opacity(0.35)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 6]))
                guard state == .lost, !reduceMotion else { return }
                let share = moment.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.pace) / Self.pace
                // Quick at first, and lost before it is there.
                let way = 1 - pow(1 - share, 2), head = from + (to - from) * 0.82 * way, tail = max(from, head - 18 * (1 - share))
                var moving = context
                moving.opacity = min(share * 8, 1) * (1 - pow(share, 3))
                moving.stroke(line(tail, head), with: .color(Hue.amber.tint.ink), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
        }
        .onScrollVisibilityChange(threshold: 0.01) { isInSight = $0 }
    }
}
