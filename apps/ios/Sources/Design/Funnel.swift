import MisotoMotion
import MisotoTheme
import SwiftUI

/// How much is left from step to step: each as high as its count, and narrowing into the next.
struct Funnel: View {
    struct Step {
        var name: LocalizedStringResource
        var count: Int
        var hue: Hue
    }

    var steps: [Step]
    var height: CGFloat = 84
    @Environment(\.misotoTheme) private var theme
    @ReduceMotion private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 2) {
            ForEach(steps.indices, id: \.self) { index in
                let share = self.share(index), next = self.share(min(index + 1, steps.count - 1))
                VStack(alignment: .leading, spacing: 12) {
                    words(index)
                    Band(from: share, to: next).fill(steps[index].hue == .gray ? theme.ink.opacity(0.14) : steps[index].hue.tint.ink).frame(height: height).animation(reduceMotion ? nil : Moves.news, value: [share, next])
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func share(_ index: Int) -> Double { Double(steps[index].count) / Double(max(steps.map(\.count).max() ?? 1, 1)) }

    private func words(_ index: Int) -> some View {
        let count = steps[index].count, before = index > 0 ? steps[index - 1].count : 0
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(count, format: .number).font(.app(.headline).monospacedDigit()).foregroundStyle(theme.ink).contentTransition(.numericText(value: Double(count)))
                if before > 0 {
                    Text(Double(count) / Double(before), format: .percent.precision(.fractionLength(0))).font(.app(.footnote).monospacedDigit()).foregroundStyle(theme.secondaryInk)
                }
            }
            Text(steps[index].name).font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
        }
        .lineLimit(1)
    }

    /// Level over most of its length, so that its height can be compared, and only then on its way to the next.
    private struct Band: Shape {
        var from: Double
        var to: Double
        var animatableData: AnimatablePair<Double, Double> {
            get { .init(from, to) }
            set { (from, to) = (newValue.first, newValue.second) }
        }

        func path(in rect: CGRect) -> Path {
            let start = max(rect.height * from, 2) / 2, end = max(rect.height * to, 2) / 2, turn = rect.minX + rect.width * 0.55, half = (turn + rect.maxX) / 2
            let round = min(4, start)
            return Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.midY - start + round))
                path.addQuadCurve(to: CGPoint(x: rect.minX + round, y: rect.midY - start), control: CGPoint(x: rect.minX, y: rect.midY - start))
                path.addLine(to: CGPoint(x: turn, y: rect.midY - start))
                path.addCurve(to: CGPoint(x: rect.maxX, y: rect.midY - end), control1: CGPoint(x: half, y: rect.midY - start), control2: CGPoint(x: half, y: rect.midY - end))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY + end))
                path.addCurve(to: CGPoint(x: turn, y: rect.midY + start), control1: CGPoint(x: half, y: rect.midY + end), control2: CGPoint(x: half, y: rect.midY + start))
                path.addLine(to: CGPoint(x: rect.minX + round, y: rect.midY + start))
                path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.midY + start - round), control: CGPoint(x: rect.minX, y: rect.midY + start))
                path.closeSubpath()
            }
        }
    }
}
