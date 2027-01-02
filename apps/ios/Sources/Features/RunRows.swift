import SwiftUI

/// A run of one agent that is over: what it was about and how it ended.
struct EndedRow: View {
    var run: Run
    var at: Date

    var body: some View {
        let outcome = Text(run.outcome?.title ?? "Ended")
        Row(title: run.title.isEmpty ? outcome : Text(verbatim: Headline(run.title).words), way: .on, minHeight: 0) {
            Dot(hue: run.hue)
        } detail: {
            Group {
                if !run.title.isEmpty { outcome } else if let seconds = run.seconds { Text("Took \(length(seconds))") }
            }
            .oneLine()
        } end: {
            When(date: run.finished ?? run.started, at: at)
        } under: {
        }
    }
}
