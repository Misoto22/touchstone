import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

extension PullState {
    var symbol: String {
        switch self {
        case .merged: "arrow.triangle.merge"
        case .closed: "xmark.circle"
        case .open, .draft, .other: "arrow.triangle.pull"
        }
    }

    /// Nothing for an open one: that is what they mostly are.
    var title: LocalizedStringResource? {
        switch self {
        case .draft: "Draft"
        case .merged: "Merged"
        case .closed: "Closed unmerged"
        case .open, .other: nil
        }
    }

    /// An open one is as well as its checks are.
    func hue(_ checks: ChangeChecks) -> Hue {
        switch self {
        case .open: checks.hue
        case .merged: .green
        case .closed: .red
        case .draft, .other: .gray
        }
    }
}

/// A pull request in the smallest room there is: its state is the picture, and how its checks are is the colour.
struct PullMark: View {
    var state: PullState
    var checks: ChangeChecks
    var size: CGFloat = 13

    var body: some View {
        Image(systemName: state.symbol).font(.system(size: size, weight: .medium)).foregroundStyle(state.hue(checks).words)
            .contentTransition(.symbolEffect(.replace)).accessibilityElement().accessibilityLabel(Text("Pull request"))
            .accessibilityValue((state.title ?? checks.title).map { Text($0) } ?? Text(verbatim: ""))
    }
}

/// Above the field of a session: the pull request of its branch, or that there could be one.
struct PullLink: View {
    var key: TalkKey
    /// What the list of sessions says of it, until more is known.
    var known: PullBrief?
    /// What it has done and committed. 0 while it is at work, for then it is not the time to ask for one.
    var commits: Int
    var manner: PullManner
    @State private var isOpen = false
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    private var told: SessionPull? { app.pulls[key]?.value }
    private var pull: PullDetail? { told?.isKnown == true ? told?.pull : told?.pull ?? known.map(PullDetail.init) }
    private var couldBe: Bool { told?.isKnown == true && told?.pull == nil && commits > 0 }

    var body: some View {
        ZStack {
            if pull != nil || couldBe {
                Button { isOpen = true } label: {
                    HStack(spacing: 6) {
                        if let pull {
                            PullMark(state: pull.state, checks: pull.checks).frame(width: 16)
                            Text(verbatim: "#\(pull.number)").monospacedDigit().fixedSize().foregroundStyle(theme.ink)
                            if pull.isOpen, told == nil || ChecksMark.says(pull) { ChecksMark(pull: pull, isAsked: told == nil) }
                        } else {
                            Image(systemName: PullState.open.symbol).foregroundStyle(theme.secondaryInk).frame(width: 16)
                            Text("Create PR").foregroundStyle(theme.ink)
                        }
                    }
                    .font(.app(.footnote, .medium)).padding(.horizontal, 12).frame(height: 32)
                    .floats(in: .capsule).frame(minHeight: Ground.touch).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityIdentifier("pull request")
                .choosing($isOpen) {
                    NavigationStack {
                        if let pull { PullPanel(key: key, pull: pull, problem: told?.problem ?? "", branch: told?.branch ?? "", manner: manner) } else {
                            NewPull(key: key, branch: told?.branch ?? "", base: app.review(of: key).changes?.base ?? "", commits: commits, manner: manner)
                        }
                    }
                }
                .transition(.opacity.combined(with: .offset(y: 8)))
            }
        }
        .animation(Moves.news, value: pull).animation(Moves.news, value: couldBe)
    }
}

/// How many checks failed and how far the others are.
private struct ChecksMark: View {
    var pull: PullDetail
    /// It is not known yet. What comes has its room already.
    var isAsked = false

    static func says(_ pull: PullDetail) -> Bool { pull.failed > 0 || pull.checks == .passed || pull.share != nil }

    var body: some View {
        HStack(spacing: 6) {
            if pull.failed > 0 {
                HStack(spacing: 2) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    Text(pull.failed, format: .number).monospacedDigit().contentTransition(.numericText()).fixedSize()
                }
                .foregroundStyle(Hue.red.words).transition(.scale.combined(with: .opacity))
            } else if pull.checks == .passed {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Hue.green.words).transition(.scale.combined(with: .opacity))
            }
            if isAsked, !Self.says(pull) { UsageRing(share: 0, size: 13, hue: .blue).breathes().transition(.opacity) }
            if let share = pull.share { UsageRing(share: share, size: 13, hue: .blue).breathes().transition(.scale.combined(with: .opacity)) }
        }
        .accessibilityElement().accessibilityLabel(pull.checks.title.map { Text($0) } ?? Text(verbatim: ""))
    }
}

/// A pull request with its checks, and the one thing that is to be done with it.
private struct PullPanel: View {
    var key: TalkKey
    var pull: PullDetail
    var problem: String
    var branch: String
    var manner: PullManner
    @State private var showsRest = false
    @Environment(AppModel.self) private var app
    private let dismiss = Leave()
    @Environment(\.misotoTheme) private var theme

    /// Checks that are shown at first, of those that somebody may want to look at.
    private static let most = 6

    var body: some View {
        SheetPage(Text("Pull request"), leaves: .close, spacing: 16) {
            head
            if !problem.isEmpty { Sign(Text(verbatim: problem), "exclamationmark.triangle", .amber).font(.app(.footnote)) }
            if let runs = pull.runs { if !runs.isEmpty { checks(runs) } } else if pull.checks != .none { Awaited(width: 220).font(.app(.subheadline)) }
            if pull.isOpen {
                notes
                deeds
            }
        }
        .animation(Moves.news, value: pull)
    }

    private var head: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: pull.title).font(.app(.callout, .semibold)).foregroundStyle(theme.ink).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    PullMark(state: pull.state, checks: pull.checks, size: 11)
                    if let title = pull.state.title { Text(title).fontWeight(.medium).foregroundStyle(pull.state.hue(pull.checks).words).fixedSize() }
                    Text(verbatim: ["#\(pull.number)", branch].filter { !$0.isEmpty }.joined(separator: " · ") + (pull.base.isEmpty ? "" : " → \(pull.base)")).lineLimit(1).truncationMode(.middle)
                }
                .font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
            }
            Spacer(minLength: 0)
            Link(destination: pull.url) { Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .medium)).foregroundStyle(theme.secondaryInk).frame(width: 30, height: 30).contentShape(.rect) }
                .buttonStyle(Pressable()).accessibilityLabel(Text("Open on GitHub")).help(Text("Open on GitHub")).padding(.top, -6).padding(.trailing, -8)
        }
    }

    private func checks(_ runs: [PullCheck]) -> some View {
        let open = runs.filter { !$0.state.isFine }, first = open.count <= Self.most + 1 ? open : Array(open.prefix(Self.most))
        let rest = runs.count - first.count
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: Text("Checks"), note: Text("\(runs.count { $0.state.isOver }) of \(runs.count)"))
            ChecksBar(runs: runs)
            TimelineView(.periodic(from: .now, by: pull.share == nil ? 60 : 1)) { time in
                VStack(spacing: 0) {
                    ForEach(first) { CheckLine(check: $0, at: time.date).transition(.opacity) }
                    if rest > 0 {
                        Button { withAnimation(Moves.room) { showsRest.toggle() } } label: {
                            HStack(spacing: 8) {
                                Image(systemName: open.count > first.count ? "ellipsis" : "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(open.count > first.count ? theme.secondaryInk : Hue.green.words).frame(width: 16)
                                (open.count > first.count ? Text("\(rest) more") : Text("\(rest) passed")).foregroundStyle(theme.secondaryInk).contentTransition(.numericText())
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.down").font(.app(.caption2, .semibold)).foregroundStyle(theme.colors.tertiaryInk).rotationEffect(.degrees(showsRest ? 180 : 0))
                            }
                            .font(.app(.footnote, .medium)).frame(minHeight: Ground.button).contentShape(.rect)
                        }
                        .buttonStyle(Pressable()).accessibilityValue(showsRest ? Text("Open") : Text("Folded"))
                        if showsRest { ForEach(runs.filter { run in !first.contains { $0.id == run.id } }) { CheckLine(check: $0, at: time.date).transition(.opacity.combined(with: .offset(y: -6))) } }
                    }
                }
            }
        }
    }

    /// Why it cannot be merged yet, or what somebody said of it.
    @ViewBuilder private var notes: some View {
        let words = pull.notes
        if !words.isEmpty { VStack(alignment: .leading, spacing: 7) { ForEach(words, id: \.symbol) { note in HStack(spacing: 8) { Image(systemName: note.symbol).imageScale(.small).frame(width: 16).accessibilityHidden(true); Text(note.words).lineLimit(2) }.foregroundStyle(note.hue.words) } }.font(.app(.footnote, .medium)) }
    }

    @ViewBuilder private var deeds: some View {
        if pull.canMend || pull.canMerge {
            HStack(spacing: 8) {
                if pull.canMend {
                    Act(pull.failed > 0 ? "Fix the checks" : "Resolve the conflicts", symbol: "wrench.and.screwdriver") {
                        try await app.client?.perform(.mendPull(talk: key, manner: manner))
                        await app.readTalks()
                        dismiss()
                    }
                    .buttonStyle(.prominent)
                }
                if pull.canMerge {
                    let act = Act("Merge", symbol: "arrow.triangle.merge", question: question) {
                        try await app.client?.perform(.mergePull(talk: key, head: pull.head))
                        // GitHub says it a moment later, and until then it is still at it.
                        for _ in 0..<16 where app.pulls[key]?.value?.pull?.state == .open { try await Task.sleep(for: .milliseconds(400)) }
                    }
                    if pull.canMend { act.buttonStyle(.quiet) } else { act.buttonStyle(.prominent) }
                }
            }
            .font(.app(.subheadline, .semibold))
        }
    }

    /// As it will be done, for that cannot be taken back.
    private var question: LocalizedStringResource {
        switch pull.method {
        case "squash": "Squash #\(String(pull.number)) into one commit and merge it into \(pull.base)?"
        case "rebase": "Put the commits of #\(String(pull.number)) on top of \(pull.base)?"
        default: "Merge #\(String(pull.number)) into \(pull.base)?"
        }
    }
}

/// There is none yet: what would go into it, and the button that asks the agent for it.
private struct NewPull: View {
    var key: TalkKey
    var branch: String
    var base: String
    var commits: Int
    var manner: PullManner
    @Environment(AppModel.self) private var app
    private let dismiss = Leave()
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        SheetPage(Text("Pull request"), leaves: .close, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: base.isEmpty ? branch : "\(branch) → \(base)").font(.code(.footnote)).foregroundStyle(theme.ink).lineLimit(2)
                Text("\(commits) commits. The agent writes it by the conventions of the project.").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
            }
            Act("Create a pull request", symbol: PullState.open.symbol) {
                try await app.client?.perform(.createPull(talk: key, manner: manner))
                await app.readTalks()
                dismiss()
            }
            .buttonStyle(.prominent).font(.app(.subheadline, .semibold))
        }
    }
}

/// All checks on one line, each as wide as the others: those that passed, those that failed, and what is still to come.
private struct ChecksBar: View {
    var runs: [PullCheck]
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let passed = runs.count { $0.state.isFine }, failed = runs.count { $0.state.isOver && !$0.state.isFine }
        GeometryReader { space in
            let one = space.size.width / CGFloat(max(runs.count, 1))
            HStack(spacing: 0) {
                Hue.green.tint.ink.frame(width: one * CGFloat(passed))
                Hue.red.tint.ink.frame(width: one * CGFloat(failed))
            }
            .frame(maxWidth: .infinity, alignment: .leading).background(theme.ink.opacity(0.08))
        }
        .frame(height: Ground.bar).clipShape(.capsule).animation(Moves.news, value: runs.map(\.state)).accessibilityHidden(true)
    }
}

/// One check: how it stands, what it is, and for how long. It leads to its page.
private struct CheckLine: View {
    var check: PullCheck
    var at: Date
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        if let url = check.url { Link(destination: url) { line }.buttonStyle(Pressable()) } else { line }
    }

    private var line: some View {
        HStack(spacing: 8) {
            Group {
                if check.state == .running { Spinner(size: 15) } else { Image(systemName: check.state.symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(check.state.hue.words) }
            }
            .frame(width: 16)
            Text(verbatim: check.name).foregroundStyle(theme.ink).lineLimit(1).truncationMode(.middle)
            if !check.workflow.isEmpty { Text(verbatim: check.workflow).foregroundStyle(theme.colors.tertiaryInk).lineLimit(1).layoutPriority(-1) }
            Spacer(minLength: 6)
            if let started = check.started, check.state == .running || check.finished != nil {
                Text(verbatim: length(max((check.finished ?? at).timeIntervalSince(started), 0))).monospacedDigit().foregroundStyle(theme.secondaryInk).contentTransition(.numericText()).fixedSize()
            } else if !check.state.isOver { Text(check.state.title).foregroundStyle(theme.secondaryInk).fixedSize() }
        }
        .font(.app(.footnote, .medium)).frame(minHeight: Ground.button).contentShape(.rect)
        .accessibilityElement(children: .combine).accessibilityValue(Text(check.state.title))
    }
}

extension PullCheck: Identifiable {
    /// The same name may be in several workflows, and for several starts of one.
    public var id: String { [workflow, name, url?.absoluteString ?? ""].joined(separator: "\n") }
}

private extension CiJobState {
    var isOver: Bool { self != .planned && self != .waiting && self != .queued && self != .running }
    /// Nobody has to look at it.
    var isFine: Bool { self == .passed || self == .skipped || self == .other }
}

private extension PullDetail {
    init(_ brief: PullBrief) {
        self.init(number: brief.number, title: brief.title, url: brief.url, state: brief.state, checks: brief.checks, base: "", head: "", way: .unknown, method: "", review: .none, unresolved: 0, canMerge: false, canMend: false, runs: nil)
    }

    var isOpen: Bool { state == .open || state == .draft }
    var failed: Int { runs?.count { $0.state == .failed } ?? 0 }
    /// How many of its checks are over. Nil where none is going.
    var share: Double? {
        guard let runs, runs.contains(where: { !$0.state.isOver }) else { return nil }
        return Double(runs.count { $0.state.isOver }) / Double(runs.count)
    }

    var notes: [(words: LocalizedStringResource, symbol: String, hue: Hue)] {
        var all: [(words: LocalizedStringResource, symbol: String, hue: Hue)] = []
        if way == .conflicts { all.append(("It conflicts with \(base)", "exclamationmark.triangle", .red)) }
        if way == .behind { all.append(("\(base) has gone on since", "arrow.trianglehead.branch", .amber)) }
        if review == .refused { all.append(("Changes are asked for", "arrow.uturn.backward", .red)) }
        if review == .asked { all.append(("Waits for a review", "eye", .amber)) }
        if review == .approved { all.append(("Approved", "checkmark.seal", .green)) }
        if unresolved > 0 { all.append(("\(unresolved) open comments", "text.bubble", .amber)) }
        return all
    }
}
