import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// The jobs of a run from left to right, joined to those that they wait for. What decides how long it all takes is drawn stronger.
/// Where there is no room for columns beside each other they stand below each other.
struct JobGraph: View {
    var graph: CiGraph
    @Binding var chosen: String?
    @State private var room: CGFloat = 0
    private static let narrow: CGFloat = 560

    var body: some View {
        // A stack, for what is empty has no width to tell.
        ZStack(alignment: .topLeading) { if room > 0 { if room < Self.narrow { JobColumns(graph: graph, chosen: $chosen) } else { WideGraph(graph: graph, room: room, chosen: $chosen) } } }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
    }
}

/// Where everything is, in points at full size.
private struct Plan {
    static let node = CGSize(width: 184, height: 50), between = CGSize(width: 44, height: 14)
    var graph: CiGraph

    var size: CGSize {
        let columns = CGFloat(max(graph.columns, 1))
        return CGSize(width: columns * Self.node.width + (columns - 1) * Self.between.width, height: max(graph.rows, 1) * (Self.node.height + Self.between.height) - Self.between.height)
    }

    func frame(of node: CiNode) -> CGRect {
        CGRect(origin: CGPoint(x: CGFloat(node.column) * (Self.node.width + Self.between.width), y: node.row * (Self.node.height + Self.between.height)), size: Self.node)
    }

    /// From the end of one to the beginning of another. It bends where it arrives, so that the lines to one node come together.
    func path(_ line: CiLine) -> Path {
        let from = frame(of: graph.nodes[line.from]), to = frame(of: graph.nodes[line.to])
        let start = CGPoint(x: from.maxX, y: from.midY), end = CGPoint(x: to.minX, y: to.midY), bend = CGPoint(x: end.x - Self.between.width, y: start.y), half = Self.between.width * 0.55
        return Path {
            $0.move(to: start)
            if bend.x > start.x { $0.addLine(to: bend) }
            $0.addCurve(to: end, control1: CGPoint(x: bend.x + half, y: start.y), control2: CGPoint(x: end.x - half, y: end.y))
        }
    }
}

private struct WideGraph: View {
    var graph: CiGraph
    var room: CGFloat
    @Binding var chosen: String?
    /// Nil: as large as there is room for.
    @State private var zoom: CGFloat?
    @State private var pinched: CGFloat = 1
    @State private var pointed: String?
    @State private var position = ScrollPosition(edge: .leading)
    @State private var shown: ClosedRange<CGFloat> = 0...1
    @Environment(\.misotoTheme) private var theme
    private static let least: CGFloat = 0.5, most: CGFloat = 1.5

    private var plan: Plan { Plan(graph: graph) }
    /// Small enough for all of it, as long as it can be read.
    private var fit: CGFloat { min(max(room / plan.size.width, 0.75), 1) }
    private var scale: CGFloat { min(max((zoom ?? fit) * pinched, Self.least), Self.most) }

    var body: some View {
        let plan = plan, whole = plan.size, scale = scale, isWider = whole.width * scale > room + 1
        VStack(alignment: .leading, spacing: Space.gap) {
            ScrollView(.horizontal) {
                ZStack(alignment: .topLeading) {
                    GraphLines(graph: graph, lit: pointed ?? chosen).equatable()
                    GraphLight(graph: graph)
                    ForEach(graph.nodes) { node in
                        let frame = plan.frame(of: node)
                        JobNode(node: node, isChosen: chosen == node.key) { choose(node) }
                            .equatable().frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
                            .onHover { pointed = $0 ? node.key : pointed == node.key ? nil : pointed }
                    }
                }
                .frame(width: whole.width, height: whole.height, alignment: .topLeading)
                .scaleEffect(scale, anchor: .topLeading).frame(width: whole.width * scale, height: whole.height * scale, alignment: .topLeading)
            }
            .scrollIndicators(.never).scrollClipDisabled(!isWider).scrollDisabled(!isWider).scrollPosition($position)
            .onScrollGeometryChange(for: ClosedRange<CGFloat>.self) { at in
                let wide = max(at.contentSize.width, 1), from = min(max(at.contentOffset.x / wide, 0), 1)
                return from...min(max(from + at.containerSize.width / wide, from), 1)
            } action: { shown = $1 }
            .gesture(MagnifyGesture().onChanged { pinched = $0.magnification }.onEnded { _ in (zoom, pinched) = (scale, 1) })
            if isWider || zoom != nil || whole.width > room {
                HStack(spacing: 4) {
                    if isWider { SmallMap(graph: graph, shown: shown) { to in position.scrollTo(x: max(to * whole.width * scale - room / 2, 0)) }.transition(.opacity) }
                    Spacer()
                    sign("Smaller", "minus.magnifyingglass") { zoom = max(scale / 1.25, Self.least) }.disabled(scale <= Self.least)
                    sign("Fit", "arrow.up.left.and.arrow.down.right") { zoom = nil }.disabled(zoom == nil)
                    sign("Larger", "plus.magnifyingglass") { zoom = min(scale * 1.25, Self.most) }.disabled(scale >= Self.most)
                }
            }
        }
        .onAppear { if let going = graph.nodes.first(where: { $0.key == chosen }) ?? graph.nodes.first(where: { $0.state == .running }), isWider { position.scrollTo(x: max(plan.frame(of: going).midX * scale - room / 2, 0)) } }
    }

    private func choose(_ node: CiNode) { withAnimation(Moves.room) { chosen = chosen == node.key ? nil : node.key } }

    private func sign(_ title: LocalizedStringKey, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol) { withAnimation(Moves.room, action) }.labelStyle(.iconOnly).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.secondaryInk).frame(width: Ground.button, height: Ground.button).contentShape(.rect).buttonStyle(.plain)
    }
}

/// All lines in one drawing. It is made again only when a job changes its state or is pointed at.
private struct GraphLines: View, @MainActor Equatable {
    var graph: CiGraph
    /// The job whose lines stand out.
    var lit: String?
    @Environment(\.misotoTheme) private var theme

    static func == (one: Self, other: Self) -> Bool { one.lit == other.lit && one.graph.lines == other.graph.lines && one.graph.nodes.map(\.state) == other.graph.nodes.map(\.state) }

    var body: some View {
        let plan = Plan(graph: graph), lit = graph.nodes.firstIndex { $0.key == self.lit }
        Canvas { context, _ in
            for line in graph.lines.sorted(by: { rank($0, lit) < rank($1, lit) }) {
                let from = graph.nodes[line.from], isLit = lit == line.from || lit == line.to
                // Where the way is still to come it is only hinted at.
                let isGone = !from.isOpen, colour = from.state == .failed || from.state == .unstarted ? Hue.red.tint.ink : theme.ink
                context.stroke(
                    plan.path(line), with: .color(colour.opacity(isLit ? 0.75 : line.decides ? (isGone ? 0.5 : 0.3) : isGone ? 0.24 : 0.13)),
                    style: StrokeStyle(lineWidth: line.decides ? 2.5 : 1.25, lineCap: .round))
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func rank(_ line: CiLine, _ lit: Int?) -> Int { lit == line.from || lit == line.to ? 2 : line.decides ? 1 : 0 }
}

/// When a job has passed, light runs along its lines to those that waited for it. At all other times nothing is there.
private struct GraphLight: View {
    var graph: CiGraph
    @State private var runs: [CiLine] = []
    /// Counts what was begun, so that each is begun once.
    @State private var turn = 0
    @State private var begun = Begun()
    @Environment(\.self) private var around
    @ReduceMotion private var reduceMotion

    private final class Begun { var turn = 0 }

    var body: some View {
        LayerHost(make: LightLayer.init) { layer in
            guard begun.turn != turn else { return }
            begun.turn = turn
            let plan = Plan(graph: graph)
            layer.run(along: runs.filter { graph.nodes.indices.contains($0.to) }.map { plan.path($0).cgPath }, Hue.green.tint.ink.resolve(in: around).cgColor)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        .onChange(of: graph.nodes.map(\.state)) { old, new in
            guard !reduceMotion, old.count == new.count else { return }
            let over = Set(new.indices.filter { new[$0] == .passed && old[$0] != .passed }), found = graph.lines.filter { over.contains($0.from) }
            if !found.isEmpty { (runs, turn) = (found, turn + 1) }
        }
    }
}

/// The whole of a graph that does not fit, and which part of it is seen.
private struct SmallMap: View {
    var graph: CiGraph
    var shown: ClosedRange<CGFloat>
    var go: (CGFloat) -> Void
    @Environment(\.misotoTheme) private var theme
    private var size: CGSize {
        let whole = Plan(graph: graph).size
        return CGSize(width: 132, height: min(max(132 * whole.height / whole.width, 12), 40))
    }

    var body: some View {
        let plan = Plan(graph: graph), whole = plan.size
        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                for node in graph.nodes {
                    let frame = plan.frame(of: node), (x, y) = (size.width / whole.width, size.height / whole.height)
                    let box = CGRect(x: frame.minX * x, y: frame.minY * y, width: frame.width * x, height: max(frame.height * y, 2)).insetBy(dx: 0.5, dy: 0)
                    context.fill(Path(roundedRect: box, cornerRadius: 1), with: .color(node.state == .planned ? theme.ink.opacity(0.14) : node.state.hue.tint.ink))
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(theme.ink.opacity(0.06)).strokeBorder(theme.ink.opacity(0.35), lineWidth: 1)
                .frame(width: (shown.upperBound - shown.lowerBound) * size.width + 4, height: size.height + 6).offset(x: shown.lowerBound * size.width - 2, y: -3)
        }
        .padding(.vertical, 3).contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0).onChanged { go($0.location.x / size.width) })
        .accessibilityHidden(true)
    }
}

/// Below each other on a phone: what runs side by side stands together, and a line leads from one group to the next.
private struct JobColumns: View {
    var graph: CiGraph
    @Binding var chosen: String?
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<max(graph.columns, 1), id: \.self) { column in
                let nodes = graph.nodes.filter { $0.column == column }.sorted { $0.row < $1.row }
                if column > 0 {
                    let isReached = nodes.contains { $0.state != .planned }
                    Capsule().fill(isReached ? theme.ink.opacity(0.35) : theme.ink.opacity(0.14)).frame(width: 2, height: 18).padding(.leading, 20).padding(.vertical, 2).accessibilityHidden(true)
                }
                VStack(spacing: 6) {
                    ForEach(nodes) { node in
                        JobNode(node: node, isChosen: chosen == node.key) { withAnimation(Moves.room) { chosen = chosen == node.key ? nil : node.key } }.equatable().frame(height: 54)
                    }
                }
            }
        }
    }
}

/// One job, or all that a matrix makes of it: how it stands, how long it takes, and how that is beside its usual time.
private struct JobNode: View, @MainActor Equatable {
    var node: CiNode
    var isChosen: Bool
    var choose: () -> Void
    @Environment(\.misotoTheme) private var theme

    static func == (one: Self, other: Self) -> Bool {
        guard one.isChosen == other.isChosen, one.node != other.node else { return one.isChosen == other.isChosen }
        // Each answer moves the guess of when a job begins a little. That is not worth making all that wait again.
        guard one.node.state == .planned, let before = one.node.started, let now = other.node.started, abs(before.timeIntervalSince(now)) < 5 else { return false }
        var same = one.node
        same.started = now
        return same == other.node
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous), hue = node.state.hue, isStill = node.state == .planned || node.state == .skipped || node.state == .cancelled
        Button(action: choose) {
            HStack(spacing: 9) {
                ZStack { if node.state == .running { AtWork(colour: hue.words).transition(.opacity) } else { Image(systemName: node.state.symbol).font(.system(size: 12, weight: .bold)).foregroundStyle(hue.words).transition(.opacity.combined(with: .scale(scale: 0.6))) } }
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: node.name).font(.app(.footnote, .semibold)).foregroundStyle(isStill ? theme.secondaryInk : theme.ink).truncationMode(.middle)
                    // Over an empty line: what changes each second would otherwise lay out the whole graph.
                    Text(verbatim: " ").frame(maxWidth: .infinity, alignment: .leading).overlay(alignment: .leading) {
                        TimelineView(.periodic(from: ticks, by: node.state == .running ? 1 : node.isOpen ? 10 : 86_400)) { now in
                            HStack(spacing: 5) {
                                words(at: now.date).foregroundStyle(node.state == .waiting ? Hue.amber.words : theme.secondaryInk)
                                if let late = node.late(at: now.date) { Text(verbatim: "+\(length(late))").foregroundStyle(Hue.amber.words).accessibilityLabel(Text("\(length(late)) longer than usual")) }
                            }
                        }
                    }
                    .font(.app(.caption).monospacedDigit())
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if node.isMany { Legs(node: node) } else if !node.environment.isEmpty { Image(systemName: "paperplane").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.colors.tertiaryInk).help(node.environment).accessibilityLabel(Text(verbatim: node.environment)) }
            }
            .padding(.horizontal, 11).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background {
                ZStack {
                    shape.fill(Ground.paper)
                    shape.fill(node.state == .failed || node.state == .unstarted ? Hue.red.tint.soft.opacity(0.55) : theme.ink.opacity(isStill ? 0.015 : 0.035))
                    if node.state == .running { Filling(node: node).clipShape(shape).transition(.opacity) }
                }
            }
            .overlay { shape.strokeBorder(isChosen ? theme.accent.opacity(0.8) : node.decides ? theme.ink.opacity(0.3) : theme.ink.opacity(0.1), style: StrokeStyle(lineWidth: isChosen ? 1.5 : 1, dash: node.state == .planned ? [4, 3] : [])) }
            .contentShape(shape).animation(Moves.news, value: node.state)
        }
        .buttonStyle(Pressable())
        .accessibilityElement(children: .combine).accessibilityValue(Text(node.state.title)).accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    /// What runs counts its seconds in one picture. What waits says its guess one column after the other, so that not all are made at once.
    private var ticks: Date { Date(timeIntervalSinceReferenceDate: node.state == .running ? 0 : Double(node.column) * 0.7) }

    private func words(at now: Date) -> Text {
        switch node.state {
        case .planned:
            guard let started = node.started, started > now else { return node.usual.map { Text("takes \(length($0))") } ?? Text(node.state.title) }
            return Text("in about \(length(started.timeIntervalSince(now)))")
        case .waiting, .queued, .skipped, .unstarted, .cancelled: return Text(node.state.title)
        default:
            guard let started = node.started else { return Text(node.state.title) }
            return Text(verbatim: length(max((node.finished ?? now).timeIntervalSince(started), 0)))
        }
    }
}

/// What is done of a job that runs, as a tint that goes on behind its name. Never all of it, for it still runs.
private struct Filling: View {
    var node: CiNode

    var body: some View {
        let share = node.share(at: .now)
        if let started = node.started, let usual = node.usual, usual > 0, !node.isMany {
            Growing(colour: Hue.blue.tint.soft, share: share, goal: 0.97, seconds: (0.97 - share) * usual, way: "\(started.timeIntervalSinceReferenceDate) \(usual)")
        } else { Growing(colour: Hue.blue.tint.soft, share: share, way: node.key) }
    }
}

/// The jobs of a matrix, a small mark each, as many as there is room for.
private struct Legs: View {
    var node: CiNode
    @Environment(\.misotoTheme) private var theme
    private static let most = 8

    var body: some View {
        let states = node.jobs.map(\.state) + node.legs.map { _ in CiJobState.planned }, rows = states.count > 4 ? 2 : 1
        HStack(spacing: 5) {
            if states.count <= Self.most {
                Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                    ForEach(0..<rows, id: \.self) { row in
                        GridRow { ForEach(states.indices.filter { $0 % rows == row }, id: \.self) { RoundedRectangle(cornerRadius: 2).fill(states[$0] == .planned ? theme.ink.opacity(0.16) : states[$0].hue.tint.ink).frame(width: 7, height: 7) } }
                    }
                }
            }
            Text(states.count, format: .number).font(.app(.caption, .semibold).monospacedDigit()).foregroundStyle(theme.secondaryInk)
        }
        .fixedSize().accessibilityElement().accessibilityLabel(Text("\(states.count) jobs"))
    }
}
