import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// What the agent did in one go: one line that says what, each step behind it, and behind each of those what came of it.
struct Steps: View {
    /// Of the first of them, by which it is known whether they are shown.
    var id: String
    var uses: [Passage.Use]
    /// It is still at it.
    var isLatest: Bool
    var reader: SessionReader
    var found: Found?
    @Environment(\.misotoTheme) private var theme

    /// So many are shown at once.
    private static let most = 30

    var body: some View {
        let isOpen = reader.unfolded.contains(id)
        VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation(Moves.room) { reader.unfolded.formSymmetricDifference([id]) } } label: {
                HStack(spacing: 8) {
                    HStack(spacing: -5) { ForEach(kinds.prefix(3), id: \.self) { WorkIcon(symbol: $0.symbol, tint: $0.hue.tint, size: 24) } }
                    Text(verbatim: summary).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).lineLimit(1).contentTransition(.numericText())
                    if failed > 0 { Sign(Text(failed, format: .number), "xmark", .red).font(.app(.caption)) }
                    FoldMark(isOpen: isOpen)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 36).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityValue(isOpen ? Text("Open") : Text("Folded"))
            if isOpen { all.transition(.opacity.combined(with: .offset(y: -8))) } else if isLatest, let last = uses.last, last.ok == nil, !last.text.isEmpty {
                // What it is at, so that nobody has to open it to see.
                list([last]).transition(.opacity)
            }
        }
        .animation(Moves.news, value: uses)
        .onChange(of: found?.spot, initial: true) { unfold() }
    }

    @ViewBuilder private var all: some View {
        let isWhole = uses.count <= Self.most || reader.unfolded.contains("all/\(id)")
        VStack(alignment: .leading, spacing: 0) {
            if !isWhole { MoreButton("\(uses.count - Self.most) before these", symbol: "chevron.up") { reader.unfolded.insert("all/\(id)") }.padding(.leading, 11) }
            list(isWhole ? uses : Array(uses.suffix(Self.most)))
        }
    }

    private func list(_ shown: [Passage.Use]) -> some View {
        let here = found?.spot.flatMap { uses.indices.contains($0.piece) ? uses[$0.piece].id : nil }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(shown) { use in StepLine(use: use, reader: reader, found: use.id == here ? found : found?.within(-1)).marks(use.id == here) }
        }
        .padding(.leading, 12)
        .overlay(alignment: .leading) { Capsule().fill(theme.hairline).frame(width: 2) }
        .padding(.leading, 11)
    }

    /// What is looked for is in one of them.
    private func unfold() {
        guard let at = found?.spot?.piece else { return }
        withAnimation(Moves.room) {
            reader.unfolded.insert(id)
            if at < uses.count - Self.most { reader.unfolded.insert("all/\(id)") }
        }
    }

    private var failed: Int { uses.count { $0.ok == false } }
    private var kinds: [ToolKind] { uses.map { ToolKind($0.tool) }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    private var summary: String {
        let words = kinds.map { kind in kind.done(uses.count { ToolKind($0.tool) == kind }) }
        let all = words.joined(separator: String(localized: ", ", comment: "Between two things that were done"))
        return all.prefix(1).uppercased() + all.dropFirst()
    }
}

/// What kind of thing a tool does.
enum ToolKind: Hashable {
    case read, write, run, search, web, agent, plan, other

    init(_ tool: String) {
        switch tool {
        case "Read", "NotebookRead": self = .read
        case "Edit", "Write", "MultiEdit", "NotebookEdit": self = .write
        case "Bash", "BashOutput", "KillShell": self = .run
        case "Grep", "Glob", "ToolSearch": self = .search
        case "WebFetch", "WebSearch": self = .web
        case "Agent", "Task", "Workflow", "Skill", "SendMessage": self = .agent
        case "ExitPlanMode", "AskUserQuestion": self = .plan
        case _ where Self.keepsPlan(tool): self = .plan
        default: self = tool.contains("chrome") || tool.contains("rowser") ? .web : .other
        }
    }

    /// It writes down what there is to do, which stands over the field.
    nonisolated static func keepsPlan(_ tool: String) -> Bool { ["TodoWrite", "TaskCreate", "TaskUpdate", "update_plan"].contains(tool) }

    var symbol: String {
        switch self {
        case .read: "doc.text"
        case .write: "pencil"
        case .run: "terminal"
        case .search: "magnifyingglass"
        case .web: "globe"
        case .agent: "person.2"
        case .plan: "checklist"
        case .other: "wrench.and.screwdriver"
        }
    }

    /// While it goes on.
    var now: LocalizedStringResource {
        switch self {
        case .read: "Reading"
        case .write: "Editing"
        case .run: "Running a command"
        case .search: "Searching"
        case .web: "On the web"
        case .agent: "With another agent"
        case .plan: "Planning"
        case .other: "Using a tool"
        }
    }

    /// What was done, in the middle of a sentence.
    func done(_ count: Int) -> String {
        switch self {
        case .read: count == 1 ? String(localized: "read a file") : String(localized: "read \(count) files")
        case .write: count == 1 ? String(localized: "made an edit") : String(localized: "made \(count) edits")
        case .run: count == 1 ? String(localized: "ran a command") : String(localized: "ran \(count) commands")
        case .search: count == 1 ? String(localized: "searched once") : String(localized: "searched \(count) times")
        case .web: count == 1 ? String(localized: "opened a page") : String(localized: "opened \(count) pages")
        case .agent: count == 1 ? String(localized: "asked an agent") : String(localized: "asked \(count) agents")
        case .plan: String(localized: "updated the plan")
        case .other: count == 1 ? String(localized: "used a tool") : String(localized: "used \(count) tools")
        }
    }

    var hue: Hue {
        switch self {
        case .write: .green
        case .run: .amber
        case .web, .search, .read: .blue
        case .agent, .plan, .other: .gray
        }
    }
}

/// A step: in one line what it was, and unfolded what came of it.
private struct StepLine: View {
    var use: Passage.Use
    var reader: SessionReader
    var found: Found?
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    private var key: String { "use/\(use.id)" }

    var body: some View {
        let isOpen = reader.unfolded.contains(key), kind = ToolKind(use.tool), opens = !ToolKind.keepsPlan(use.tool), words = AttributedString(use.shown)
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(Moves.room) { reader.unfolded.formSymmetricDifference([key]) } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: use.ok == false ? "xmark" : kind.symbol).font(.app(.caption2)).foregroundStyle((use.ok == false ? .red : kind.hue).words).frame(width: 18)
                    Text(found?.marked(words, at: 0) ?? words).font(.code(.caption)).foregroundStyle(isOpen ? theme.ink : theme.secondaryInk).lineLimit(isOpen ? nil : 3).multilineTextAlignment(.leading)
                    if opens { FoldMark(isOpen: isOpen) }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 5).contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(!opens).accessibilityValue(isOpen ? Text("Open") : Text("Folded"))
            if isOpen {
                StepDetail(use: use, told: reader.told[use.id], trouble: reader.untold[use.id], isWhole: Binding { reader.unfolded.contains("all/\(key)") } set: { _ in reader.unfolded.insert("all/\(key)") })
                    .padding(.leading, 26).padding(.top, 3).padding(.bottom, 8).transition(.opacity.combined(with: .offset(y: -6)))
                    // Once more when it has ended, which is when most of it is known.
                    .task(id: use.ok) { await reader.ask(use, app.client) }
            }
        }
    }
}

/// Turns down when what is behind it is shown.
struct FoldMark: View {
    var isOpen: Bool
    @Environment(\.misotoTheme) private var theme

    var body: some View { Image(systemName: "chevron.right").font(.app(.caption2, .semibold)).foregroundStyle(theme.colors.tertiaryInk).rotationEffect(.degrees(isOpen ? 90 : 0)) }
}

/// Leads from the first lines of something to all of it.
struct MoreButton: View {
    var words: LocalizedStringResource
    var symbol: String
    var act: () -> Void

    init(_ words: LocalizedStringResource, symbol: String = "chevron.down", act: @escaping () -> Void) { (self.words, self.symbol, self.act) = (words, symbol, act) }
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Button { withAnimation(Moves.room) { act() } } label: {
            Label { Text(words) } icon: { Image(systemName: symbol).imageScale(.small) }.labelIconToTitleSpacing(5)
                .font(.app(.caption, .medium)).foregroundStyle(theme.secondaryInk).padding(.horizontal, 12).frame(height: 32).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
