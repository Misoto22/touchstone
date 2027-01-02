import MisotoMotion
import MisotoTheme
import SwiftUI

/// The words as they are heard. New ones come up out of the paper one after the other, though the model gives several at once.
struct HeardWords: View {
    /// What was written before.
    var before: String
    var heard: String
    @State private var arrivals = Arrivals()
    @State private var height: CGFloat = 24
    @Environment(\.misotoTheme) private var theme

    private static let most: CGFloat = 168

    var body: some View {
        ScrollView {
            TimelineView(.animation) { now in
                let shown = arrivals.text(of: heard, at: now.date, ink: theme.ink)
                Group {
                    if before.isEmpty, heard.isEmpty { Text("Listening") .foregroundStyle(theme.colors.tertiaryInk) } else { Text("\(Text(verbatim: before.isEmpty ? "" : before + " "))\(Text(shown))") }
                }
                .font(.app(.body)).foregroundStyle(theme.ink).frame(maxWidth: .infinity, alignment: .leading)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { now in withAnimation(Moves.room) { height = now } }
        }
        .frame(height: min(height, Self.most)).defaultScrollAnchor(.bottom).scrollIndicators(.hidden)
        .accessibilityElement().accessibilityLabel(Text(verbatim: before + heard)).accessibilityIdentifier("heard")
    }
}

/// When each letter came.
@MainActor
private final class Arrivals {
    private var letters: [Character] = []
    private var times: [Date] = []
    /// Seconds between two letters that came at once, and until one is fully there.
    private static let step = 0.028, fade = 0.35

    func text(of heard: String, at now: Date, ink: Color) -> AttributedString {
        let new = Array(heard)
        if new != letters {
            let same = zip(new, letters).prefix { $0 == $1 }.count
            times = Array(times.prefix(same))
            var next = max(now, times.last?.addingTimeInterval(Self.step) ?? now)
            // Never far behind what is said.
            let step = min(Self.step, 0.45 / Double(max(new.count - same, 1)))
            for _ in same..<new.count {
                times.append(next)
                next.addTimeInterval(step)
            }
            letters = new
        }
        let there = times.prefix { $0 <= now }.count
        let whole = times.prefix(there).prefix { now.timeIntervalSince($0) >= Self.fade }.count
        var text = AttributedString(String(letters.prefix(whole)))
        for at in whole..<there {
            var letter = AttributedString(String(letters[at]))
            letter.foregroundColor = ink.opacity(now.timeIntervalSince(times[at]) / Self.fade)
            text += letter
        }
        return text
    }
}

/// How loud it is, as it goes by: the latest on the right, and dots where nobody spoke.
struct Waveform: View {
    var levels: [Float]
    /// When the last of them came.
    var last: Date
    @ReduceMotion private var reduceMotion
    @Environment(\.misotoTheme) private var theme

    private static let step: CGFloat = 6, width: CGFloat = 3, beat = 0.1

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { now in
            Canvas { context, size in
                // It moves on between two beats, so that it flows instead of jumping.
                let share = reduceMotion ? 1 : min(max(now.date.timeIntervalSince(last) / Self.beat, 0), 1)
                for at in 0...Int(size.width / Self.step) + 1 {
                    let place = levels.count - 1 - at, x = size.width - Self.width - (CGFloat(at) - 1 + share) * Self.step - Self.step
                    let level = place >= 0 ? CGFloat(levels[place]) : 0
                    // The newest grows out of a dot.
                    let height = Self.width + (size.height - Self.width) * level * (at == 0 ? share : 1)
                    let bar = CGRect(x: x, y: (size.height - height) / 2, width: Self.width, height: height)
                    let edge = min(max((x + Self.width) / 28, 0), 1)
                    context.fill(Path(roundedRect: bar, cornerRadius: Self.width / 2), with: .color(theme.ink.opacity((level > 0.05 ? 1 : 0.35) * edge)))
                }
            }
        }
        .frame(height: 28).frame(maxWidth: .infinity).accessibilityHidden(true)
    }
}
