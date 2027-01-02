import MisotoMotion
import SwiftUI

/// The sessions in which the words of a search were said. The computers look for them, so they come a moment after everything else.
struct Sayings {
    var words = ""
    /// Nil while they are looked for.
    var found: Sought?
}

extension AppModel {
    var isLookingThroughSayings: Bool { !sayings.words.isEmpty && sayings.found == nil }

    /// Waits until nobody writes any more, and asks every computer.
    func seek(_ words: String) async {
        let words = words.trimmingCharacters(in: .whitespaces)
        guard words.count > 1 else { return sayings = Sayings() }
        guard words != sayings.words || sayings.found == nil else { return }
        sayings = Sayings(words: words)
        guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
        // One that cannot look has found nothing. What is on this device is there already.
        let found = (try? await client?.seek(words)) ?? Sought(found: [], away: [], isWhole: false)
        guard !Task.isCancelled, sayings.words == words else { return }
        withAnimation(Moves.news) { sayings.found = found }
    }
}
