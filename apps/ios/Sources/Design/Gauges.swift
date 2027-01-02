import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

extension Animation {
    /// From one reading to the next, which comes in three seconds: what goes on never stands still.
    fileprivate static let untilRead = Animation.linear(duration: 3)
}

/// How far something is, in a bar.
struct ShareBar: View {
    var share: Double
    var hue: Hue
    /// Where it stands for one of several things, and not for how one is.
    var colour: Color?
    /// A mark across it, where something stops.
    var limit: Double?
    /// What the remainder says, where it is not simply still to come.
    var rest: Hue?
    @ReduceMotion private var reduceMotion
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Capsule().fill(rest?.tint.ink ?? colour?.opacity(0.18) ?? hue.tint.soft).frame(height: Ground.bar)
            .overlay(alignment: .leading) {
                Filling(share: min(share, 1)).fill(colour ?? hue.tint.ink).animation(reduceMotion ? nil : .untilRead, value: share)
            }
            // Where the row moves, the filling moves with it, and only its length is drawn slowly.
            .geometryGroup()
            .overlay {
                if let limit {
                    GeometryReader { space in
                        Capsule().fill(theme.ink).frame(width: 2, height: 12).offset(x: space.size.width * limit - 1, y: -3)
                    }
                }
            }
            .uncovers(from: .leading, after: 0.2)
            .accessibilityHidden(true)
    }
}

/// A capsule over the first part of the width.
private struct Filling: Shape {
    var share: Double
    var animatableData: Double {
        get { share }
        set { share = newValue }
    }

    nonisolated func path(in rect: CGRect) -> Path {
        Capsule().path(in: CGRect(x: 0, y: 0, width: max(rect.height, rect.width * share), height: rect.height))
    }
}

/// The steps of a run in a line, each as long as it usually takes. What is done is full, what goes
/// on fills, and what is ahead is pale.
struct StepTrack: View {
    var run: Run
    var at: Date
    @ReduceMotion private var reduceMotion

    var body: some View {
        // The shortest are still to be seen.
        let usual = run.stages.compactMap(\.usual)
        let typical = usual.isEmpty ? 1 : usual.reduce(0, +) / Double(usual.count)
        let lengths = run.stages.map { max($0.usual ?? typical, typical * 0.35) }, whole = lengths.reduce(0, +)
        GeometryReader { space in
            let room = space.size.width - 3 * Double(max(lengths.count - 1, 0))
            HStack(spacing: 3) {
                ForEach(Array(run.stages.enumerated()), id: \.offset) { index, stage in
                    let hue = stage.state == .failed ? Hue.red : Hue.blue
                    Capsule().fill(hue.tint.soft)
                        .overlay(alignment: .leading) {
                            if stage.state == .running {
                                Filling(share: share(of: stage)).fill(hue.tint.ink)
                                    .animation(reduceMotion ? nil : .untilRead, value: at)
                                    .breathes()
                            } else if stage.state == .done || stage.state == .failed {
                                Capsule().fill(hue.tint.ink).transition(.opacity)
                            }
                        }
                        .frame(width: max(8, room * lengths[index] / whole))
                }
            }
        }
        .frame(height: 6)
        .uncovers(from: .leading, after: 0.2)
        .accessibilityHidden(true)
    }

    private func share(of stage: Stage) -> Double {
        guard let started = stage.started, let usual = stage.usual, usual > 0 else { return 0.5 }
        return min(max(at.timeIntervalSince(started) / usual, 0.05), 0.95)
    }
}

extension View {
    /// Comes and goes a little for as long as something is at work.
    func breathes() -> some View { modifier(Breath()) }
}

private struct Breath: ViewModifier {
    @State private var isInSight = true
    @ReduceMotion private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion { content } else {
            // By the clock, for an animation without an end would also draw every change of place for ever. Each step is a fortieth at most, which
            // nobody sees, and the window is not laid out with every picture of the screen for it.
            TimelineView(.animation(minimumInterval: 1 / 24, paused: !isInSight)) { now in
                content.opacity(0.775 + 0.225 * cos(now.date.timeIntervalSinceReferenceDate * .pi / 1.1))
            }
            .inSight($isInSight)
        }
    }
}

/// The latest workflow runs: as tall as they took long, in the colour of how they ended.
struct WorkflowColumns: View {
    var actions: Actions
    var at: Date
    var most = 10
    var width: CGFloat = 5
    /// Spread over the whole width, as a chart of its own.
    var fills = false

    private struct Column: Identifiable {
        var id: Int
        var hue: Hue
        var isGoing: Bool
        var started: Date
        var seconds: Double
    }

    var body: some View {
        let shown = columns, longest = shown.map(\.seconds).max() ?? 1
        HStack(alignment: .bottom, spacing: fills ? 0 : width * 0.7) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, column in
                GeometryReader { space in
                    // By the root, for some take minutes and some seconds.
                    let height = max(width, space.size.height * (column.seconds / longest).squareRoot())
                    Group {
                        if column.isGoing { Capsule().fill(column.hue.tint.ink).breathes() } else { Capsule().fill(column.hue.tint.ink) }
                    }
                    .frame(height: height)
                    .uncovers(from: .bottom, after: Double(index) * 0.03)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .frame(width: width)
                .frame(maxWidth: fills ? .infinity : nil)
            }
        }
        .accessibilityHidden(true)
    }

    private var columns: [Column] {
        let going = (actions.workflows ?? []).filter(\.isGoing).map {
            Column(id: $0.id, hue: $0.state.hue, isGoing: true, started: $0.started, seconds: max(at.timeIntervalSince($0.started), 1))
        }
        let past = actions.past.map {
            Column(id: $0.id, hue: $0.state.hue, isGoing: false, started: $0.started, seconds: max($0.seconds, 1))
        }
        return (going + past).sorted { $0.started < $1.started }.suffix(most)
    }
}

/// A part of a whole where it lies in it: what came before it is to its left.
struct SpanBar: View {
    var from: Double
    var share: Double
    var hue: Hue
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Capsule().fill(theme.ink.opacity(0.06)).frame(height: Ground.bar)
            .overlay {
                GeometryReader { room in
                    let width = max(room.size.width * share, Ground.bar)
                    Capsule().fill(hue.tint.ink).frame(width: width).offset(x: min(room.size.width * from, room.size.width - width))
                }
            }
            .accessibilityHidden(true)
    }
}
