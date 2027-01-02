import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// A run that is over: what it was about, how it ended, and what it took.
struct DoneRow: View {
    var listed: ListedRun
    var at: Date
    @Environment(AppModel.self) private var app

    var body: some View {
        let run = listed.run, outcome = run.outcome ?? .other
        Row(title: run.title.isEmpty ? Text(outcome.title) : Text(verbatim: Headline(run.title).words), way: .on, lines: 2) {
            ProjectTile(name: listed.project, repositories: app.repositories(of: listed.project, or: listed.repository))
                .overlay(alignment: .bottomTrailing) { AgentBadge(name: run.loop).offset(x: 5, y: 5) }
        } detail: {
            HStack(spacing: 6) {
                if !run.title.isEmpty { Sign(Text(outcome.title), outcome.symbol, run.hue).font(.app(.subheadline, .medium)).fixedSize() }
                Text(verbatim: (run.title.isEmpty ? "" : "· ") + ago(run.finished ?? run.started, at: at)).font(.app(.footnote)).lineLimit(1)
            }
            facts(run).font(.app(.footnote)).oneLine()
        } end: {
        } under: {
        }
    }

    private func facts(_ run: Run) -> Text {
        var words = Text("\(listed.project) · \(run.agent)")
        if let pull = run.pull { words = Text("\(words) · #\(String(pull))") }
        if let seconds = run.seconds, seconds >= 1 { words = Text("\(words) · \(length(seconds))") }
        return words
    }
}

/// Which agent it was, in the corner of the project's icon.
private struct AgentBadge: View {
    var name: String
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Image(systemName: AgentLook(name).symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(theme.ink)
            .frame(width: 20, height: 20).background(theme.colors.surface, in: .circle).overlay { Circle().strokeBorder(theme.hairline) }
            .accessibilityHidden(true)
    }
}

/// What the agents brought in the last days, all together and one by one.
struct Yield: View {
    var results: [LoopResult]
    var projects: [Project]
    @Environment(\.misotoTheme) private var theme

    private struct Sum: Identifiable {
        var id: String
        var runs = 0, pulls = 0, merged = 0, tokens = 0
        var open = 0, declined = 0
        var searched = 0, total = 0

        /// What became of its pull requests.
        var fates: [Split.Part] {
            [.init(name: "Merged", count: merged, hue: .green), .init(name: "Open", count: open, hue: .blue), .init(name: "Declined", count: declined, hue: .gray)]
        }
    }

    var body: some View {
        let sums = sums, all = sums.reduce(into: Sum(id: "")) {
            $0.runs += $1.runs
            $0.pulls += $1.pulls
            $0.merged += $1.merged
            $0.tokens += $1.tokens
            $0.open += $1.open
            $0.declined += $1.declined
        }
        if !sums.isEmpty {
            RowSection("Agents", note: Text("last 30 days")) {
                Funnel(steps: [.init(name: "Runs", count: all.runs, hue: .gray), .init(name: "Pull requests", count: all.pulls, hue: .blue), .init(name: "Merged", count: all.merged, hue: .green)])
                    .padding(Space.margin)
                Figures(items: [(all.open.formatted(), "Open"), (all.declined.formatted(), "Declined"), (short(all.tokens), "Tokens")]).padding(Space.margin)
            }
            ForEach(Duty.allCases, id: \.self) { duty in
                let own = sums.filter { Duty(of: $0.id) == duty }
                if !own.isEmpty { RowSection(duty.title) { ForEach(own) { line($0) } } }
            }
        }
    }

    private func line(_ sum: Sum) -> some View {
        Row(title: AgentLook(sum.id).title) {
            AgentIcon(name: sum.id)
        } detail: {
            brought(sum).oneLine()
        } end: {
            if sum.total > 0 {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Double(sum.searched) / Double(sum.total), format: .percent.precision(.fractionLength(0)))
                    Text("of the files read").font(.app(.caption)).foregroundStyle(theme.secondaryInk)
                }
            }
        } under: {
            if sum.pulls > 0 { SplitBar(parts: sum.fates, height: 6) }
        }
    }

    private func brought(_ sum: Sum) -> Text {
        if sum.runs == 0 { return Text("Did not run yet") }
        let runs = Text("\(sum.runs) runs")
        if sum.pulls == 0 { return runs }
        let pulls = Text("\(runs) · \(Text("\(sum.pulls) pull requests"))")
        return sum.merged == 0 ? pulls : Text("\(pulls) · \(Text("\(sum.merged) merged"))")
    }

    /// Every agent that is set up somewhere or has run, the busiest first.
    private var sums: [Sum] {
        var found: [String: Sum] = [:]
        for place in projects.flatMap(\.repositories) {
            for agent in place.agents { found[agent.name, default: Sum(id: agent.name)].runs += 0 }
            for each in place.searched {
                found[each.loop, default: Sum(id: each.loop)].searched += each.searched
                found[each.loop, default: Sum(id: each.loop)].total += each.total
            }
        }
        for each in results {
            found[each.loop, default: Sum(id: each.loop)].runs += each.runs
            found[each.loop]!.pulls += each.pulls
            found[each.loop]!.merged += each.merged
            found[each.loop]!.tokens += each.tokens
            found[each.loop]!.open += each.open
            found[each.loop]!.declined += each.declined
        }
        return found.values.sorted { ($1.runs, $0.id) < ($0.runs, $1.id) }
    }
}
