import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// The way of a change until it is merged, as one line. Whatever is on it is a dot where it stands now, and goes on along the line when
/// it gets further.
struct WayToMerge: View {
    var project: Project
    var at: Date
    @Namespace private var dots
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    private struct Thing: Identifiable { var id: String; var hue: Hue; var isMoving = false }

    private struct Stage: Identifiable {
        var id: Int
        var name: LocalizedStringResource
        var symbol: String
        var count: Int
        var things: [Thing]
        var way: Place
        /// Said only where it is more than a number.
        var words: Text?
        var hue = Hue.gray
    }

    /// Of each stage, so many are drawn. The number says the rest.
    private static let most = 8

    private var stages: [Stage] {
        let known = project.repositories.compactMap(\.development), issues = known.reduce(0) { $0 + $1.openIssues } + project.repositories.reduce(0) { $0 + $1.tasks.count }
        let working = (app.talks.value?.sessions ?? []).filter { $0.project == project.name && $0.isRunning }.map { Thing(id: "\($0.machine) \($0.id)", hue: .blue, isMoving: true) }
        // One that an agent raised is in both lists.
        let own = project.repositories.flatMap(\.pulls), others = project.repositories.flatMap(\.changes).filter { change in !own.contains { $0.url == change.url } }
        let open = own.map { ($0.url.absoluteString, $0.checks) } + others.map { ($0.url.absoluteString, $0.checks) }
        let checked = open.filter { $0.1 == .running || $0.1 == .failed }, ready = open.filter { $0.1 != .running && $0.1 != .failed }, failed = checked.count { $0.1 == .failed }
        let week = project.weeks.last?.commits ?? 0, name = project.name
        return [
            .init(id: 0, name: "Plan", symbol: "list.bullet", count: issues, things: (0..<min(issues, Self.most)).map { Thing(id: "plan \($0)", hue: .gray) }, way: .list(.issues, project: name)),
            .init(id: 1, name: "Code", symbol: "chevron.left.forwardslash.chevron.right", count: working.count, things: working, way: .project(name, .sessions)),
            .init(id: 2, name: "Checks", symbol: "checklist", count: checked.count, things: checked.map { Thing(id: $0.0, hue: $0.1 == .failed ? .red : .blue, isMoving: $0.1 == .running) }, way: .list(.pulls, project: name), words: failed > 0 ? Text("\(failed) failed") : nil, hue: failed > 0 ? .red : .gray),
            .init(id: 3, name: "Review", symbol: "eye", count: ready.count, things: ready.map { Thing(id: $0.0, hue: $0.1 == .passed ? .green : .gray) }, way: .list(.pulls, project: name)),
            .init(id: 4, name: "Merged", symbol: "arrow.triangle.merge", count: week, things: (0..<min(week, Self.most)).map { Thing(id: "merged \($0)", hue: .green) }, way: .list(.changes, project: name), words: week > 0 ? Text("this week") : project.lastCommit.map { Text(verbatim: ago($0, at: at)) }),
        ]
    }

    var body: some View {
        let stages = stages
        VStack(alignment: .leading, spacing: Space.title) {
            SectionTitle(title: Text("From plan to merge"))
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(stages) { stage in
                    NavigationLink(value: stage.way) { column(stage, isLast: stage.id == stages.last?.id) }.buttonStyle(Pressable()).frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 6).padding(.vertical, Space.margin).card().animation(Moves.news, value: stages.map { $0.things.map(\.id) })
        }
        .follows(.talks)
    }

    private func column(_ stage: Stage, isLast: Bool) -> some View {
        VStack(spacing: 8) {
            pile(stage).frame(height: 44, alignment: .bottom)
            ZStack {
                HStack(spacing: 0) {
                    Rectangle().fill(stage.id == 0 ? .clear : theme.ink.opacity(0.16))
                    Rectangle().fill(isLast ? .clear : theme.ink.opacity(0.16))
                }
                .frame(height: 2)
                Image(systemName: stage.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(stage.count == 0 ? theme.colors.tertiaryInk : theme.ink).frame(width: 26, height: 26).background(Ground.paper, in: .circle).overlay { Circle().strokeBorder(theme.ink.opacity(0.16), lineWidth: 1.5) }
            }
            VStack(spacing: 1) {
                Text(stage.count, format: .number).font(.app(.title3).monospacedDigit()).foregroundStyle(stage.count == 0 ? theme.colors.tertiaryInk : theme.ink).contentTransition(.numericText())
                Text(stage.name).font(.app(.footnote, .medium)).foregroundStyle(theme.secondaryInk)
                (stage.words ?? Text(verbatim: " ")).font(.app(.caption)).foregroundStyle(stage.hue == .gray ? theme.colors.tertiaryInk : stage.hue.words)
            }
            .lineLimit(1).minimumScaleFactor(0.8)
        }
        .contentShape(.rect).accessibilityElement(children: .combine)
    }

    /// From below, two beside each other.
    private func pile(_ stage: Stage) -> some View {
        let shown = Array(stage.things.prefix(Self.most))
        return VStack(spacing: 3) {
            ForEach(stride(from: 0, to: shown.count, by: 2).reversed(), id: \.self) { at in
                HStack(spacing: 3) {
                    ForEach(shown[at..<min(at + 2, shown.count)]) { thing in
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(thing.hue == .gray ? theme.ink.opacity(0.22) : thing.hue.tint.ink).frame(width: 16, height: 7).breathes(thing.isMoving).matchedGeometryEffect(id: thing.id, in: dots)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// Swells a little while it is at work.
    @ViewBuilder
    fileprivate func breathes(_ isMoving: Bool) -> some View {
        if isMoving { phaseAnimator([1.0, 0.5]) { $0.opacity($1) } animation: { _ in .easeInOut(duration: 0.9) } } else { self }
    }
}
