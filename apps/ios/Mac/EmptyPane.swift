import MisotoMotion
import MisotoTheme
import SwiftUI

/// A place on the desk that waits for somebody to choose what goes there: what lies behind, and the latest sessions.
struct EmptyPane: View {
    var way: Way
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    private static let most = 7

    var body: some View {
        let placed = Set(app.desk.tree.placed.compactMap { app.session(in: Way(pane: $0)) })
        let all = (app.talks.value?.sessions ?? []).filter { $0.isArchived != true && !placed.contains($0.key) && app.own[$0.key] == nil }.sorted { $0.updated > $1.updated }.prefix(Self.most)
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text("What goes here?").font(.app(.subheadline, .medium)).foregroundStyle(theme.ink).padding(.horizontal, 10).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
                ForEach(all) { line($0) }
                Button { app.close(way); app.beginSession() } label: { row("square.and.pencil", theme.secondaryInk, Text("New session"), nil) }.buttonStyle(.plain)
            }
            .frame(maxWidth: 420).padding(.horizontal, 20).padding(.vertical, 24).frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never).defaultScrollAnchor(.center, for: .alignment).follows(.talks)
    }

    private func line(_ talk: Talk) -> some View {
        Button { app.fill(way, with: talk.key) } label: { row(talk.symbol, talk.kind.map { SessionKindLook($0).hue.words } ?? theme.secondaryInk, Text(verbatim: talk.name), talk.project) }.buttonStyle(.plain).carries(talk)
    }

    private func row(_ symbol: String, _ colour: Color, _ name: Text, _ project: String?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(colour).frame(width: 20)
            name.foregroundStyle(theme.ink)
            Spacer(minLength: 8)
            if let project { Text(verbatim: project).foregroundStyle(theme.secondaryInk).layoutPriority(-1) }
        }
        .font(.app(.subheadline)).lineLimit(1).padding(.horizontal, 10).frame(height: 34).contentShape(.rect).answersPointer()
    }
}
