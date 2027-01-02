import MisotoMotion
import SwiftUI

/// How things move in this app. All of them are springs: one that is turned round halfway goes on from where it is, and as fast.
@MainActor enum Moves {
    /// What is chosen, from one place to another.
    static var choice: Animation? { Motion.unlessReduced(.spring(duration: 0.24, bounce: 0.12)) }
    /// The same, where keys go through a list and nobody wants to wait for it.
    static var key: Animation? { Motion.unlessReduced(.spring(duration: 0.14, bounce: 0)) }
    /// Something opens or closes, and what is below makes room.
    static var room: Animation? { Motion.unlessReduced(.spring(duration: 0.32, bounce: 0.06)) }
    /// Lines that come, go and change places because there is news.
    static var news: Animation? { Motion.unlessReduced(.spring(duration: 0.42, bounce: 0.08)) }
    /// A picture is there, or words take the place of others. Only the light changes, so it is no matter who wants less motion.
    static let light = Animation.spring(duration: 0.28, bounce: 0)
    /// The pointer comes, which is answered at once, or goes, which nobody has to notice.
    static func pointer(_ isOver: Bool) -> Animation { .spring(duration: isOver ? 0.08 : 0.22, bounce: 0) }
}

extension View {
    /// Words that become others: the old ones melt into the new.
    func melts(with words: some Hashable) -> some View { modifier(Melts(words: AnyHashable(words))) }
}

private struct Melts: ViewModifier {
    var words: AnyHashable
    @ReduceMotion private var reduceMotion

    func body(content: Content) -> some View {
        ZStack(alignment: .leading) { content.id(words).transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace)) }
            .animation(Moves.light, value: words)
    }
}
