import MisotoMotion
import MisotoTheme
import SwiftUI

/// Words that are still on their way, or the words once they are there. Until then a light runs over the place they will take, as
/// tall as a line of them.
struct Awaited: View {
    var words: Text?
    var width: CGFloat = 96

    init(_ words: Text? = nil, width: CGFloat = 96) { (self.words, self.width) = (words, width) }

    var body: some View {
        if let words { words.transition(.opacity) } else {
            // The line gives the height, in whatever size the words will have.
            Text(verbatim: " ").frame(width: width, alignment: .leading)
                .overlay { Gleam().padding(.vertical, 3) }
                .accessibilityElement().accessibilityLabel(Text("Loading"))
        }
    }
}

private struct Gleam: View {
    @State private var isInSight = true
    @ReduceMotion private var reduceMotion
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Capsule().fill(theme.ink.opacity(0.07)).overlay {
            if !reduceMotion {
                // By the clock, so that all of them on a page run together.
                TimelineView(.animation(paused: !isInSight)) { now in
                    let share = now.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.5) / 1.5
                    LinearGradient(
                        colors: [.clear, theme.ink.opacity(0.13), .clear], startPoint: UnitPoint(x: share * 2.4 - 1.2, y: 0.5), endPoint: UnitPoint(x: share * 2.4 - 0.4, y: 0.5))
                }
                .clipShape(.capsule)
            }
        }
        .inSight($isInSight)
    }
}
