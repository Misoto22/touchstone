import MisotoMotion
import MisotoTheme
import SwiftUI

/// How good the line to a screen is. A tap shows it in numbers.
struct LineSign: View {
    var film: MacFilm
    @State private var isOpen = false

    var body: some View {
        Button { withAnimation(Moves.room) { isOpen.toggle() } } label: {
            HStack(spacing: 8) {
                if film.isLive, let line = film.line {
                    Image(systemName: "cellularbars", variableValue: line.strength).foregroundStyle(line.strength > 0.5 ? Hue.green.words : line.strength > 0.3 ? Hue.amber.words : Hue.red.words)
                    Text(verbatim: "\(line.delay) ms")
                    if isOpen {
                        Text("\(line.pictures) pictures/s")
                        Text(verbatim: "\(line.megabits.formatted(.number.precision(.fractionLength(1)))) Mbit/s")
                    }
                } else {
                    Spinner()
                    film.fault == nil ? Text("Connecting") : Text("Connecting again")
                }
            }
            .font(.app(.caption, .medium)).monospacedDigit().foregroundStyle(.white).padding(.horizontal, 12).frame(minHeight: 32).contentShape(.capsule)
        }
        .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule).accessibilityIdentifier("line")
    }
}
