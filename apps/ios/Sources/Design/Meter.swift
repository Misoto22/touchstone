import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

extension Hue {
    /// Of something that gets worse the fuller it is.
    static func load(_ share: Double) -> Hue { share >= 0.9 ? .red : share >= 0.75 ? .amber : .blue }
}

/// A share of something that changes all the time, in a short bar with its name and its figure.
struct Meter: View {
    var share: Double
    var measure: Measure
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(measure.name).foregroundStyle(theme.secondaryInk)
                Spacer(minLength: 0)
                Text(share, format: .percent.precision(.fractionLength(0))).font(.app(.caption, .semibold).monospacedDigit()).foregroundStyle(theme.ink)
                    .contentTransition(.numericText(value: share))
            }
            .font(.app(.caption)).lineLimit(1).minimumScaleFactor(0.8)
            ShareBar(share: share, hue: measure.alarm(share) ?? .blue)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Bytes, as memory is counted.
func size(_ bytes: Double) -> String { Int64(bytes).formatted(.byteCount(style: .memory)) }
/// Bytes a second, as a network is counted.
func speed(_ bytes: Double) -> String { "\(Int64(bytes).formatted(.byteCount(style: .decimal, spellsOutZero: false)))/s" }
