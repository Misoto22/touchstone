import MisotoComponents
import MisotoTheme
import SwiftUI

/// Finds anything by some of its words, and until somebody writes, shows what is worth a look, where to go and what can be begun.
struct SearchPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var words = ""
    @State private var kind = FindKind.all

    var body: some View {
        Page(refresh: app.readProjects) {
            LoadedContent(loaded: app.projects) { projects, at in
                Pills(selection: $kind, choices: FindKind.allCases.map { .init(value: $0, name: Text($0.name)) }) { Image(systemName: $0.symbol).imageScale(.small) }
                let groups = app.find(words, kind, at: at)
                if groups.isEmpty, app.isLookingThroughSayings { LooksThroughSayings() } else if groups.isEmpty { if words.isEmpty { EmptyScene("Nothing here yet", systemImage: kind.symbol) } else { ContentUnavailableView.search(text: words) } }
                ForEach(groups) { group in
                    RowSection(group.title, note: Text(group.count, format: .number)) {
                        ForEach(group.items) { item in Button { app.follow(item, openURL) } label: { line(item) }.buttonStyle(Pressable()) }
                        if group.count > group.items.count, kind == .all, group.kind != .all { ToAll(count: group.count) { kind = group.kind } }
                    }
                }
                if words.isEmpty, kind == .all { Browse(projects: projects, at: at) }
            }
        }
        .named("Search")
        .looksFor($words, prompt: "Projects, sessions, packages, commits")
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .follows(.projects, .talks, .control)
        .task(id: words) { await app.seek(words) }
    }

    private func line(_ item: Finding) -> some View {
        Row(title: Text(verbatim: item.title)) { FindingMark(mark: item.mark, size: Space.icon) } detail: { if !item.note.isEmpty { Text(verbatim: item.note).oneLine() } } end: {
            HStack(spacing: 8) {
                if !item.end.isEmpty { Text(verbatim: item.end).font(.app(.footnote)).monospacedDigit() }
                if let hue = item.hue { Circle().fill(hue.tint.ink).frame(width: 8, height: 8) }
            }
        } under: {}
    }
}

/// Nothing was found here, and the computers still look.
struct LooksThroughSayings: View {
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(spacing: 12) {
            Spinner()
            Text("Looking through what was said").font(.app(.subheadline)).foregroundStyle(theme.secondaryInk)
        }
        .frame(maxWidth: .infinity, minHeight: 200)
    }
}
