import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Runs again what failed, once.
struct RunAgain: View {
    var repository: String
    var run: Int
    var isAll = false
    @Environment(AppModel.self) private var app

    var body: some View {
        Act(isAll ? "Run all again" : "Run again", symbol: "arrow.clockwise", question: isAll ? "Run all of its jobs again?" : "Run the jobs that failed again?") {
            try await app.change(.runAgain(repository: repository, run: run, isAll: isAll))
        }
    }
}

struct CancelRun: View {
    var repository: String
    var run: Int
    @Environment(AppModel.self) private var app

    var body: some View {
        Act("Cancel", symbol: "stop.fill", role: .destructive, question: "Cancel this run?") { try await app.change(.cancelRun(repository: repository, run: run)) }
    }
}

/// A run that waits for a yes before it goes to an environment.
struct Approval: View {
    var repository: String
    var run: Int
    var read: () async -> Void
    @State private var waiting: [CiWaiting] = []
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let mine = waiting.filter(\.may).map(\.name), names = waiting.map(\.name).formatted(.list(type: .and))
        VStack(alignment: .leading, spacing: Space.gap) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill").foregroundStyle(Hue.amber.words).accessibilityHidden(true)
                (names.isEmpty ? Text("Waits for approval") : Text("Waits for a yes before \(names)")).font(.app(.callout, .semibold)).foregroundStyle(theme.ink).contentTransition(.opacity)
            }
            if !mine.isEmpty {
                HStack(spacing: 8) {
                    Act("Approve", symbol: "checkmark", question: "Let it go on to \(mine.formatted(.list(type: .and)))?") { try await answer(mine, isYes: true) }.buttonStyle(.prominent)
                    Act("Reject", symbol: "xmark", role: .destructive, question: "Stop it before \(mine.formatted(.list(type: .and)))?") { try await answer(mine, isYes: false) }.buttonStyle(.quiet)
                }
                .font(.app(.callout, .medium))
            } else if !waiting.isEmpty { Text("Somebody else has to say it").font(.app(.footnote)).foregroundStyle(theme.secondaryInk) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(Space.margin).card()
        .task { if let news = try? await app.client?.waiting(run, in: repository) { withAnimation(Moves.news) { waiting = news } } }
    }

    private func answer(_ names: [String], isYes: Bool) async throws {
        try await app.client?.perform(.answerRun(repository: repository, run: run, environments: names, isYes: isYes))
        withAnimation(Moves.news) { waiting = [] }
        await read()
    }
}
