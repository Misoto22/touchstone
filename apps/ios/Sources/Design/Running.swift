import MisotoTheme
import SwiftUI

/// How long something has been going on, second by second.
///
/// A label of the system that is written anew by itself. The text of SwiftUI for this looks at the clock many times a second, and has
/// the whole page put together again each time.
struct Running: View {
    var since: Date
    @Environment(\.fontResolutionContext) private var fonts
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        RunningLabel(since: since, font: Font.app(.footnote).monospacedDigit().resolve(in: fonts).ctFont, colour: theme.secondaryInk).fixedSize()
    }

    static func words(since: Date) -> String {
        let passed = Duration.seconds(max(Date.now.timeIntervalSince(since), 0).rounded(.down))
        return passed.formatted(.time(pattern: passed < .seconds(3600) ? .minuteSecond : .hourMinuteSecond))
    }

    /// Writes at once and then with each second that is over.
    @MainActor static func tick(since: Date, _ write: @escaping @MainActor (String) -> Void) -> Task<Void, Never> {
        Task {
            while !Task.isCancelled {
                write(words(since: since))
                let passed = Date.now.timeIntervalSince(since)
                try? await Task.sleep(for: .seconds(passed.rounded(.down) + 1.01 - passed))
            }
        }
    }
}
