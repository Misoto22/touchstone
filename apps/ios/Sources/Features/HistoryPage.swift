import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Every run that is over, by day. The latest day is open, and any can be looked for.
struct HistoryPage: View {
    private enum Filter: CaseIterable {
        case all, changes, trouble

        func takes(_ run: Run) -> Bool {
            switch self {
            case .all: true
            case .changes: run.pull != nil || run.outcome == .proposed
            case .trouble: !run.fine || run.outcome == .waiting
            }
        }
    }

    @Environment(AppModel.self) private var app
    @State private var filter = Filter.all
    @State private var words = ""
    /// Days that are open at first.
    private static let open = 1

    var body: some View {
        SidePages(
            selection: $filter,
            choices: [
                .init(value: .all, name: "All", symbol: "tray.full"), .init(value: .changes, name: "Pull requests", symbol: "arrow.triangle.pull"),
                .init(value: .trouble, name: "Trouble", symbol: "exclamationmark.triangle"),
            ], refresh: app.readRuns
        ) { filter in
            LoadedContent(loaded: app.runs) { runs, at in
                let shown = runs.filter { !$0.run.isRunning && filter.takes($0.run) && [$0.run.title, $0.project, $0.run.loop].match(words) }
                if shown.isEmpty { EmptyScene("None of this kind", systemImage: "clock.arrow.circlepath") }
                VStack(spacing: Space.gap) {
                    ForEach(Array(days(shown).enumerated()), id: \.element.day) { index, each in
                        Fold(title: name(of: each.day, at: at), items: each.runs, isOpen: index < Self.open || !words.isEmpty) {
                        } line: { listed in
                            NavigationLink(value: Place.run(listed.id)) { DoneRow(listed: listed, at: at) }.buttonStyle(Pressable())
                        }
                    }
                }
            }
        }
        .named("History")
        .looksFor($words, prompt: "Runs, projects, agents")
        .follows(.runs)
    }

    private func name(of day: Date, at: Date) -> LocalizedStringResource {
        if Calendar.current.isDate(day, inSameDayAs: at) { return "Today" }
        if Calendar.current.isDate(day, inSameDayAs: at.addingTimeInterval(-86_400)) { return "Yesterday" }
        return "\(day.formatted(.dateTime.weekday(.wide).month().day()))"
    }

    private func days(_ runs: [ListedRun]) -> [(day: Date, runs: [ListedRun])] {
        Dictionary(grouping: runs) { Calendar.current.startOfDay(for: $0.run.started) }.sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
    }
}
