import SwiftUI

/// The one loop that reads something, for all pages that show it.
@MainActor
final class Follower {
    var count = 0
    var returns = 0
    var loop: Task<Void, Never>?
}

extension View {
    /// Keeps these up to date while the page is in sight and the app in front.
    func follows(_ feeds: Feed...) -> some View { follows(feeds) }
    func follows(_ feeds: [Feed]) -> some View { modifier(Follows(feeds: feeds)) }

    /// Does something again and again while the page is in sight and the app in front.
    func keepsReading(every seconds: @escaping @MainActor () -> Double, _ read: @escaping @MainActor () async -> Void) -> some View {
        modifier(KeepsReading(seconds: seconds, read: read))
    }
}

/// Begun anew when the app comes to the front, and when the computer answers again.
private struct Cue: Hashable {
    var isActive: Bool
    var returns: Int
    var feeds: [Feed] = []
}

private struct Follows: ViewModifier {
    var feeds: [Feed]
    @Environment(\.scenePhase) private var phase
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.task(id: Cue(isActive: phase.isInSight, returns: app.watch.returns, feeds: feeds)) {
            guard phase.isInSight else { return }
            await withDiscardingTaskGroup { group in
                for feed in feeds { group.addTask { await app.follow(feed) } }
            }
        }
    }
}

private struct KeepsReading: ViewModifier {
    var seconds: @MainActor () -> Double
    var read: @MainActor () async -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.task(id: Cue(isActive: phase.isInSight, returns: app.watch.returns)) {
            guard phase.isInSight else { return }
            while !Task.isCancelled {
                await read()
                try? await Task.sleep(for: .seconds(seconds()))
            }
        }
    }
}
