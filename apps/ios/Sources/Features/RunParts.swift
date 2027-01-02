import MisotoComponents
import MisotoTheme
import SwiftUI

/// What a page is about: its picture, its name, and how it stands.
struct Head<Picture: View>: View {
    var title: Text
    /// Nil while it is on its way.
    var detail: Text?
    /// What it is made with.
    var techs: [String] = []
    @ViewBuilder var picture: Picture
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: Ground.isTable ? Space.gap : 14) {
            picture
            VStack(alignment: .leading, spacing: 2) {
                title.font(.app(.title2)).foregroundStyle(theme.ink).contentTransition(.opacity).accessibilityAddTraits(.isHeader)
                if !techs.isEmpty { TechLine(names: techs).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk) }
                Awaited(detail, width: 150).font(.app(.subheadline).monospacedDigit()).foregroundStyle(theme.secondaryInk).contentTransition(.numericText())
            }
            Spacer(minLength: 0)
        }
    }
}

/// A run that has ended: what came of it, when, and what it took.
struct RunSummary: View {
    var run: Run
    var outcome: Outcome
    var project: String
    var at: Date
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Head(title: run.title.isEmpty ? Text(outcome.title) : Text(verbatim: run.title), detail: Text("\(project) · \(moment(run.finished ?? run.started, at: at))")) {
                WorkIcon(symbol: outcome.symbol, tint: run.hue.tint, size: 56)
            }
            if !run.title.isEmpty || !run.remark.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(outcome.title).font(.app(.callout, .semibold)).foregroundStyle(run.hue.words)
                    if !run.remark.isEmpty {
                        Text(verbatim: run.remark).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).textSelection(.enabled)
                    }
                }
            }
            Figures(items: [(run.seconds.map(length) ?? "–", "Took"), (run.attempts.formatted(), "Attempts"), (run.tokens > 0 ? short(run.tokens) : "–", "Tokens")])
                .padding(Space.margin).card()
        }
    }
}

/// The steps of a run that has ended, each with how much of its time it took.
struct RunStages: View {
    var run: Run

    var body: some View {
        // One after the other, each where the last one ended.
        let times = run.stages.map { $0.seconds ?? 0 }, whole = max(times.reduce(0, +), 1)
        RowSection("Steps", note: run.seconds.map { Text("\(length($0)) in all") }, inset: 0) {
            ForEach(Array(run.stages.enumerated()), id: \.offset) { index, stage in
                let hue = stage.state == .failed ? Hue.red : stage.seconds == nil ? .gray : Hue.blue
                Row(title: Text(stage.name.title), minHeight: 0) {
                } detail: {
                    if stage.state == .failed {
                        Sign(stage.detail.isEmpty ? Text("Failed") : Text(verbatim: stage.detail), "exclamationmark.triangle", .red)
                    }
                } end: {
                    if let seconds = stage.seconds { Text(verbatim: length(seconds)) } else { Text("Not reached").font(.app(.footnote)).foregroundStyle(Hue.gray.words) }
                } under: {
                    if let seconds = stage.seconds { SpanBar(from: times[..<index].reduce(0, +) / whole, share: seconds / whole, hue: hue) }
                }
            }
        }
    }
}

/// A run that goes on, in one card: what it is about, what it does this moment, and its steps on a clock.
struct RunNow: View {
    var run: Run
    /// With the steps one by one.
    var isWhole = true
    var at: Date
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let share = run.clock(at: at).share
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Group { if run.title.isEmpty { Text(run.current?.name.title ?? "Starting") } else { Text(verbatim: run.title) } }
                        .font(.app(.headline)).foregroundStyle(theme.ink).lineLimit(3)
                    Text(verbatim: run.time(at: at)).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).contentTransition(.numericText())
                }
                Spacer(minLength: 0)
                Text(share, format: .percent.precision(.fractionLength(0))).font(.app(.title2)).foregroundStyle(theme.ink)
                    .contentTransition(.numericText(value: share))
            }
            StepTrack(run: run, at: at)
            if run.attempts > 1 { Sign(Text("Sent back, now round \(run.attempts)"), "arrow.uturn.backward", .amber).font(.app(.footnote, .medium)) }
            if let doing = run.doing {
                doing.font(.code(.footnote)).foregroundStyle(theme.secondaryInk).lineLimit(1).truncationMode(.middle)
                    .id("\(run.tool) \(run.target)").transition(.push(from: .bottom).combined(with: .opacity))
            }
            if isWhole {
                Divider().overlay(theme.hairline)
                StepClock(run: run, at: at).padding(.trailing, -12)
            }
        }
        .padding(Space.margin)
        .card()
    }
}
