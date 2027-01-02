import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// The jobs, each with a bar from when it began to when it ended, all on the same clock. Those still to come stand where they will be.
struct JobClock: View {
    var graph: CiGraph
    @Binding var chosen: String?
    @State private var showsAll = false
    private static let most = 12

    private struct Line: Identifiable {
        var id: String
        var node: CiNode
        var name: String
        var state: CiJobState
        var started: Date?
        /// Or when it is likely to.
        var ends: Date?
    }

    var body: some View {
        let isGoing = graph.nodes.contains(where: \.isOpen), lines = lines
        TimelineView(.periodic(from: .now, by: isGoing ? 1 : 3600)) { now in
            let from = lines.compactMap(\.started).min() ?? now.date
            let to = max(lines.compactMap { $0.ends ?? ($0.started == nil ? nil : now.date) }.max() ?? now.date, from.addingTimeInterval(1))
            let side = jobsAtOnce(jobs: graph.nodes.flatMap(\.jobs), now: now.date), shown = showsAll || lines.count <= Self.most + 1 ? lines : Array(lines.prefix(Self.most))
            RowSection("Jobs", note: side > 1 ? Text("\(lines.count) jobs, up to \(side) at once") : Text("\(lines.count) jobs, one after another"), inset: 0) {
                ForEach(shown) { line in
                    Button { withAnimation(Moves.room) { chosen = chosen == line.node.key ? nil : line.node.key } } label: { ClockRow(name: line.name, state: line.state, started: line.started, ends: line.ends, decides: line.node.decides, isChosen: chosen == line.node.key, from: from, to: to, at: now.date) }.buttonStyle(Pressable())
                }
                if shown.count < lines.count { ToAll(count: lines.count) { withAnimation(Moves.room) { showsAll = true } } }
            }
        }
    }

    /// In the order in which they begin.
    private var lines: [Line] {
        let all = graph.nodes.flatMap { node in
            node.jobs.map { Line(id: "\(node.key) \($0.id)", node: node, name: $0.name, state: $0.state, started: $0.started ?? (node.isMany ? nil : node.started), ends: $0.finished ?? (node.isMany ? nil : node.due)) }
                + (node.jobs.isEmpty && node.legs.isEmpty ? [Line(id: node.key, node: node, name: node.name, state: node.state, started: node.started, ends: node.due)] : node.legs.map { Line(id: "\(node.key) \($0)", node: node, name: $0, state: .planned, started: node.started, ends: node.due) })
        }
        return all.enumerated().sorted { ($0.element.started ?? .distantFuture, $0.offset) < ($1.element.started ?? .distantFuture, $1.offset) }.map(\.element)
    }
}

private struct ClockRow: View {
    var name: String
    var state: CiJobState
    var started: Date?
    var ends: Date?
    var decides: Bool
    var isChosen: Bool
    var from: Date
    var to: Date
    var at: Date
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: state.symbol).font(.system(size: 12, weight: .bold)).foregroundStyle(state.hue.words).frame(width: 16)
                Text(verbatim: name).font(.app(.footnote, isChosen || decides ? .semibold : .medium)).foregroundStyle(state == .planned ? theme.secondaryInk : theme.ink).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if let started, state != .planned, state != .waiting, state != .queued { Text(verbatim: length(max((state == .running ? at : ends ?? at).timeIntervalSince(started), 0))).monospacedDigit().contentTransition(.numericText()) } else { Text(state.title) }
            }
            .font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
            if let started {
                GeometryReader { space in
                    let whole = to.timeIntervalSince(from), width = space.size.width, end = ends ?? at
                    let begins = started.timeIntervalSince(from) / whole * width
                    let takes = max((state == .running ? at : end).timeIntervalSince(started) / whole * width, 6), will = max(end.timeIntervalSince(started) / whole * width, takes)
                    Capsule().fill(theme.ink.opacity(0.05))
                    if state.hue == .blue || state == .planned || state == .waiting { Capsule().strokeBorder(theme.ink.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [3, 3])).frame(width: will).offset(x: min(begins, width - 6)) }
                    if state != .planned, state != .waiting { Capsule().fill(state.hue.tint.ink.opacity(decides || state.hue != .green ? 1 : 0.6)).frame(width: takes).offset(x: min(begins, width - 6)).animation(.linear(duration: 1), value: at) }
                }
                .frame(height: 6).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Space.margin).padding(.vertical, 9).contentShape(.rect)
        .accessibilityElement(children: .combine).accessibilityValue(Text(state.title)).accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
