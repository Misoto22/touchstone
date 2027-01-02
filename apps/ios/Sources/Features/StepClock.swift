import MisotoComponents
import SwiftUI

/// The steps of a run on a clock: each waits for the one before it.
struct StepClock: View {
    var run: Run
    var at: Date

    private typealias Clock = MisotoWorkTimeline<Never>

    var body: some View {
        let clock = run.clock(at: at)
        Clock(
            now: at,
            lanes: .init(Text(verbatim: ""), detail: Text(verbatim: ""), []),
            steps: .init(Text("Steps"), detail: clock.number.map { Text("\($0) of \(run.stages.count)") } ?? Text(verbatim: ""), steps(clock.steps)),
            nowLabel: Text("Now \(at.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()))"), least: 60, showsAllPast: true
        )
        .environment(\.workTimelineStyle, .touchstone)
    }

    private func steps(_ times: [StepTime]) -> [Clock.Step] {
        zip(run.stages, times).enumerated().map { index, pair in
            let (stage, time) = pair
            return Clock.Step(
                id: index,
                row: .init(
                    title: Text(stage.name.title), symbol: stage.name.symbol, tint: (stage.state == .failed ? .red : Hue.blue).tint,
                    note: stage.rounds > 1 ? Text("\(note(stage)) · ×\(stage.rounds)") : note(stage), isBad: stage.state == .failed),
                time: time.onAxis)
        }
    }

    private func note(_ stage: Stage) -> Text {
        switch stage.state {
        case .done, .failed: Text(verbatim: stage.seconds.map(length) ?? "")
        case .running: stage.started.map { Text(verbatim: length(at.timeIntervalSince($0))) } ?? Text("Now")
        case .ahead, .skipped, .other: stage.usual.map { Text(verbatim: "~\(length($0))") } ?? Text("Later")
        }
    }
}

extension StepTime {
    fileprivate var onAxis: WorkAxis.Step {
        let state: WorkAxis.Step.State =
            switch state {
            case .done: .done
            case .failed: .failed
            case .running: .running
            case .ahead, .skipped, .other: .waiting
            }
        return WorkAxis.Step(state, startedAt: started, endedAt: ended, aboutStartAt: aboutStart, aboutDoneAt: aboutEnd)
    }
}
