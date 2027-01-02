import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// What is chosen in a run: its steps and how long each took, and of one that failed the lines of its log that matter.
struct JobDetail: View {
    var node: CiNode
    var run: Int
    var repository: String
    /// Of a matrix, one of its jobs.
    @State private var leg: Int
    @State private var told: [Int: CiSteps] = [:]
    @State private var trouble: Trouble?
    @State private var showsAll = false
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    private static let most = 8

    init(node: CiNode, run: Int, repository: String) {
        (self.node, self.run, self.repository) = (node, run, repository)
        _leg = State(initialValue: (node.jobs.first { $0.state == .failed || $0.state == .unstarted } ?? node.jobs.first { $0.state == .running } ?? node.jobs.first)?.id ?? 0)
    }

    private var job: CiJob? { node.jobs.first { $0.id == leg } ?? node.jobs.first }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.gap) {
            HStack(spacing: 8) {
                SectionTitle(title: Text(verbatim: node.name), note: node.usual.map { Text("usually \(length($0))") })
                if let job { Link(destination: job.url) { Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.secondaryInk).frame(width: 24, height: 24).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel(Text("Open on GitHub")) }
            }
            if node.isMany, !node.jobs.isEmpty {
                Pills(selection: $leg, choices: node.jobs.map { .init(value: $0.id, name: Text(verbatim: short($0.name))) }) { id in
                    Circle().fill((node.jobs.first { $0.id == id }?.state ?? .planned).hue.tint.ink).frame(width: 7, height: 7)
                }
            }
            if let job { steps(job) } else { Text(node.isMany ? "\(node.legs.count) jobs, once its turn comes" : "Its steps show once it runs").font(.app(.subheadline)).foregroundStyle(theme.secondaryInk) }
        }
        .task(id: [leg, job?.state == .running ? 1 : 0, job?.done ?? 0]) { await read() }
    }

    @ViewBuilder
    private func steps(_ job: CiJob) -> some View {
        let known = told[job.id]
        if let notes = known?.notes, !notes.isEmpty, job.state != .passed { ForEach(notes.prefix(2), id: \.self) { Text(verbatim: $0).font(.app(.footnote)).foregroundStyle(Hue.red.words).lineLimit(4).textSelection(.enabled) } }
        if let all = known?.steps, !all.isEmpty {
            let shown = showsAll || all.count <= Self.most + 1 ? all : brief(all)
            VStack(spacing: 0) {
                let longest = all.compactMap(\.seconds).max() ?? 1
                ForEach(shown) { StepRow(step: $0, longest: longest) }
                if shown.count < all.count {
                    Button { withAnimation(Moves.room) { showsAll = true } } label: { Text("Show all \(all.count) steps").font(.app(.footnote, .medium)).foregroundStyle(theme.secondaryInk).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading).padding(.leading, 26).contentShape(.rect) }.buttonStyle(Pressable())
                }
            }
        } else if known == nil { Pending(trouble: trouble, minHeight: 80) }
        if job.state != .queued, job.state != .waiting, job.state != .planned, job.state != .skipped, job.state != .unstarted { JobLog(job: job, run: run, repository: repository).id(job.id) }
    }

    /// Those that say something: what failed, what runs, and what took longest, in their order.
    private func brief(_ all: [CiStep]) -> [CiStep] {
        let first = all.filter { $0.state != .passed && $0.state != .skipped }, rest = all.filter { $0.state == .passed }.sorted { ($0.seconds ?? 0) > ($1.seconds ?? 0) }
        return (first + rest).prefix(Self.most).sorted { $0.number < $1.number }
    }

    /// What tells one of a matrix from the others: "test (3.14, macos)" is "3.14, macos".
    private func short(_ name: String) -> String {
        guard let from = name.firstIndex(of: "("), name.hasSuffix(")") else { return name }
        return String(name[name.index(after: from)...].dropLast())
    }

    private func read() async {
        guard let job, job.state != .queued, job.state != .waiting else { return }
        do {
            guard let news = try await app.client?.steps(of: job.id, of: run, in: repository) else { return }
            withAnimation(told[job.id] == nil ? nil : Moves.news) { told[job.id] = news }
            trouble = nil
        } catch { if !Task.isCancelled { trouble = Trouble(error) } }
    }
}

private extension CiStep {
    var seconds: Double? { started.flatMap { started in finished.map { max($0.timeIntervalSince(started), 0) } } }
}

/// A step, with a bar that is as long as it took beside the longest.
private struct StepRow: View {
    var step: CiStep
    var longest: Double
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: step.state.symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(step.state == .passed ? theme.colors.tertiaryInk : step.state.hue.words).frame(width: 16)
                .contentTransition(.symbolEffect(.replace))
            Text(verbatim: step.name).foregroundStyle(step.state == .failed ? Hue.red.words : step.state == .skipped ? theme.secondaryInk : theme.ink).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            if let seconds = step.seconds {
                if seconds >= 1 { Capsule().fill(theme.ink.opacity(0.16)).frame(width: max(64 * seconds / max(longest, 1), 2), height: 3).frame(width: 64, alignment: .trailing).accessibilityHidden(true) }
                Text(verbatim: length(seconds)).monospacedDigit().foregroundStyle(theme.secondaryInk).frame(minWidth: 52, alignment: .trailing)
            } else if step.state == .running, let started = step.started {
                TimelineView(.periodic(from: .now, by: 1)) { now in Text(verbatim: length(max(now.date.timeIntervalSince(started), 0))).monospacedDigit().contentTransition(.numericText()).foregroundStyle(Hue.blue.words) }
            }
        }
        .font(.app(.footnote)).frame(minHeight: 28)
        .accessibilityElement(children: .combine).accessibilityValue(Text(step.state.title))
    }
}

/// The part of a log where it went wrong, and what was before it when somebody asks. One that passed is only read when it is asked for.
private struct JobLog: View {
    var job: CiJob
    var run: Int
    var repository: String
    @State private var lines: [CiLogLine] = []
    @State private var first = 0
    @State private var isReading = false
    @State private var problem: String?
    @State private var hasRead = false
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Group {
            if hasRead {
                VStack(alignment: .leading, spacing: 0) {
                    if first > 0 {
                        Button { Task { await read(before: first) } } label: {
                            HStack(spacing: 6) { if isReading { Spinner(size: 12) } else { Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold)) }; Text("\(first) lines before") }
                                .font(.app(.caption, .medium)).foregroundStyle(theme.secondaryInk).frame(maxWidth: .infinity, minHeight: 30).contentShape(.rect)
                        }
                        .buttonStyle(Pressable()).disabled(isReading)
                    }
                    ScrollView(.horizontal) {
                        LazyVStack(alignment: .leading, spacing: 0) { ForEach(Array(lines.enumerated()), id: \.offset) { line($0.offset + first, $0.element) } }.padding(.vertical, 8)
                    }
                    .scrollIndicators(.never)
                    if lines.isEmpty { Text("It wrote nothing").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).padding(Space.gap) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).card().transition(.opacity)
            } else if isReading { Awaited(width: 260).font(.app(.footnote)) } else {
                Button { Task { await read() } } label: { Label("Show log", systemImage: "text.alignleft").font(.app(.footnote, .medium)).foregroundStyle(theme.secondaryInk).frame(minHeight: 30).contentShape(.rect) }.buttonStyle(Pressable())
            }
        }
        .refusal($problem)
        .task { if job.state == .failed { await read() } }
    }

    private func line(_ number: Int, _ line: CiLogLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: "\(number + 1)").foregroundStyle(theme.colors.tertiaryInk.opacity(0.7)).frame(width: 40, alignment: .trailing)
            Text(verbatim: line.text.isEmpty ? " " : line.text).foregroundStyle(ink(line.kind)).fontWeight(line.kind == .title ? .semibold : .regular).fixedSize().textSelection(.enabled)
        }
        .font(.code(.caption)).padding(.trailing, Space.gap).padding(.vertical, 1)
        .background(alignment: .leading) { if line.kind == .error || line.kind == .wrong { Hue.red.tint.soft.opacity(0.7).frame(width: 4_000) } }
    }

    private func ink(_ kind: CiLogKind) -> Color {
        switch kind {
        case .error, .wrong: Hue.red.words
        case .warning: Hue.amber.words
        case .title: theme.ink
        case .command: Hue.blue.words
        case .plain: theme.secondaryInk
        }
    }

    private func read(before: Int? = nil) async {
        guard let client = app.client, !isReading else { return }
        isReading = true
        defer { isReading = false }
        problem = await whyRefused {
            let part = try await client.log(of: job.id, of: run, in: repository, before: before)
            withAnimation(before == nil ? Moves.room : nil) { (lines, first, hasRead) = (part.lines + (before == nil ? [] : lines), part.first, true) }
        }
    }
}
