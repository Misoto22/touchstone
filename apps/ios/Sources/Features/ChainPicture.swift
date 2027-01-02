import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// The way of a change from a commit to the people who use it: what it passes, how well each part is, and which version is where.
/// Side by side where there is room, and below each other on a phone.
struct ChainPicture: View {
    var chain: Chain
    var at: Date
    @State private var room: CGFloat = 0
    /// Where the way leaves the line, and where it arrives at each lane.
    @State private var start: CGFloat = 0
    @State private var ends: [ChainAim: CGFloat] = [:]
    @State private var deploys: DeployWish?
    @Environment(\.misotoTheme) private var theme
    private static let wide: CGFloat = 620, fan: CGFloat = 40, space = "chain"

    /// What is in the lanes is not told twice.
    private var line: [ChainLink] { chain.links.filter { $0.kind != .environment && $0.kind != .address } }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.title) {
            HStack(spacing: Space.gap) {
                SectionTitle(title: Text("From commit to people"))
                Spacer(minLength: Space.gap)
                chain.sign.font(.app(.footnote, .semibold)).contentTransition(.opacity)
                if chain.links.contains(where: { $0.kind == .delivery && $0.state != .absent && $0.why != .notRead }) { DeployButton(project: chain.project).font(.app(.footnote, .semibold)) }
            }
            VStack(alignment: .leading, spacing: Space.margin) {
                // A stack, for what is empty has no width to tell.
                ZStack(alignment: .topLeading) {
                    if room >= Self.wide {
                        HStack(alignment: .center, spacing: 0) {
                            links.frame(maxWidth: .infinity)
                            fanned.frame(width: Self.fan)
                            lanes.frame(width: max(room * 0.42, 270))
                        }
                    } else if room > 0 {
                        VStack(alignment: .leading, spacing: 0) {
                            links
                            Trail(hue: chain.lanes.last.map { $0.places.isEmpty && $0.apps.isEmpty ? .gray : .green } ?? .gray, isFlowing: isFlowing, isUpright: true).frame(width: 2, height: 22).padding(.vertical, 6)
                                // From under the last stop, where the change is when it gets there.
                                .frame(width: room / CGFloat(max(line.count, 1))).frame(maxWidth: .infinity, alignment: .trailing)
                            lanes
                        }
                    }
                }
                .coordinateSpace(.named(Self.space))
                .frame(maxWidth: .infinity, alignment: .leading).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
                if let link = chain.pressing { ChainStep(link: link, project: chain.project, at: at).id("\(link.kind) \(link.why)").transition(.opacity) }
            }
            .padding(Space.margin).card()
        }
        .sheet(item: $deploys) { DeploySheet(project: chain.project, wish: $0).asSheet() }
    }

    private var isFlowing: Bool { chain.lanes.flatMap(\.places).contains { $0.place.state == .deploying } || chain.links.contains { $0.kind == .delivery && $0.state == .moving } }

    private var links: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(line) { link in
                ChainStop(link: link, project: chain.project, at: at, isFirst: link.kind == line.first?.kind, isEnd: link.kind == line.last?.kind && room < Self.wide, next: line.first { $0.kind.order > link.kind.order })
                    .frame(maxWidth: .infinity)
                    .background {
                        if link.kind == line.last?.kind {
                            Color.clear.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).minY + Space.icon / 2 } action: { start = $0 }
                        }
                    }
            }
        }
    }

    private var fanned: some View {
        let lanes = chain.lanes, (start, ends) = (start, ends)
        return GeometryReader { box in
            let above = box.frame(in: .named(Self.space)).minY
            ZStack {
                ForEach(lanes, id: \.aim) { lane in
                    if let end = ends[lane.aim] {
                        let isThere = !lane.places.isEmpty || !lane.apps.isEmpty, isIll = lane.places.contains { $0.place.isIll }
                        Bend(from: CGPoint(x: 0, y: start - above), to: CGPoint(x: Self.fan - 4, y: end - above))
                            .stroke(isIll ? Hue.red.tint.ink : isThere ? Hue.green.tint.ink : theme.colors.tertiaryInk, style: StrokeStyle(lineWidth: lane.aim == .production ? 2.5 : 1.5, lineCap: .round, dash: isThere ? [] : [1, 6])).opacity(0.6)
                        if lane.places.contains(where: { $0.place.state == .deploying }) { Glint(path: Bend(from: CGPoint(x: 0, y: start - above), to: CGPoint(x: Self.fan - 4, y: end - above)).path(in: .zero)) }
                    }
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private var lanes: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(chain.lanes, id: \.aim) { lane in
                LaneCard(lane: lane, before: chain.lanes.last { $0.aim == .staging && lane.aim == .production }, project: chain.project, isKnown: isKnown, hasProduction: chain.lanes.last.map { !$0.places.isEmpty || !$0.apps.isEmpty } ?? false, at: at) { deploys = $0 }
                    .background { Color.clear.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).midY } action: { ends[lane.aim] = $0 } }
            }
        }
    }

    private var isKnown: Bool { !chain.links.contains { $0.kind == .environment && $0.why == .notRead } }
}

extension ChainKind {
    /// As a change passes them.
    fileprivate var order: Int {
        switch self {
        case .code: 0
        case .ci: 1
        case .runner: 2
        case .build: 3
        case .delivery: 4
        case .environment: 5
        case .address: 6
        }
    }
}

extension ChainLink {
    /// Of its mark and of the line to it.
    fileprivate var hue: Hue { isBehind && state != .broken ? .gray : state.hue }
}

/// One part of the way, with its half of the line to the next.
private struct ChainStop: View {
    var link: ChainLink
    var project: String
    var at: Date
    var isFirst: Bool
    /// Nothing goes on beside it.
    var isEnd: Bool
    var next: ChainLink?
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let label = VStack(spacing: 7) {
            HStack(spacing: 5) {
                trail(to: link, isHidden: isFirst, isSecond: true)
                mark
                trail(to: next, isHidden: isEnd, isSecond: false)
            }
            VStack(spacing: 2) {
                Text(link.kind.title).font(.app(.footnote, .semibold)).foregroundStyle(link.state == .absent ? theme.secondaryInk : theme.ink)
                link.short(at: at).font(.app(.caption, .medium).monospacedDigit()).foregroundStyle(link.hue == .gray || link.state == .well ? theme.secondaryInk : link.hue.words).contentTransition(.numericText())
            }
            .lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 2)
        }
        // What lies behind a fault says little now.
        .opacity(link.isBehind ? 0.5 : 1).contentShape(.rect).accessibilityElement(children: .combine)
        if let way = link.way(in: project) { NavigationLink(value: way) { label }.buttonStyle(Pressable()).help(Text(link.kind.title)) } else { label }
    }

    private var mark: some View {
        let shape = Circle(), isThere = link.state != .absent
        return Image(systemName: link.kind.symbol).font(.system(size: Space.icon * 0.38, weight: .semibold)).foregroundStyle(isThere ? link.hue.tint.ink : theme.colors.tertiaryInk)
            .frame(width: Space.icon, height: Space.icon).background(isThere ? link.hue.tint.soft : .clear, in: shape)
            .overlay {
                if let share = link.share { shape.trim(from: 0, to: share).stroke(link.hue.tint.ink, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90)).animation(Moves.news, value: share) } else if !isThere {
                    shape.strokeBorder(theme.colors.tertiaryInk.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                } else if link.state == .broken { shape.strokeBorder(link.hue.tint.ink, lineWidth: 1.5) }
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func trail(to next: ChainLink?, isHidden: Bool, isSecond: Bool) -> some View {
        let to = next ?? link
        Trail(hue: to.state == .absent ? .gray : to.hue, isFlowing: next?.state == .moving, isDotted: to.state == .absent, isSecond: isSecond).frame(height: 2).frame(maxWidth: .infinity).opacity(isHidden ? 0 : to.isBehind && !link.isBehind ? 0.5 : 1)
    }
}

/// A piece of the line. Light runs along it while something is on its way.
private struct Trail: View {
    var hue: Hue
    var isFlowing = false
    var isUpright = false
    var isDotted = false
    /// Two pieces make the line from one mark to the next, and light goes through both. Nil: it is the whole line.
    var isSecond: Bool?
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        GeometryReader { box in
            let path = Path {
                $0.move(to: isUpright ? CGPoint(x: 1, y: 0) : CGPoint(x: 0, y: 1))
                $0.addLine(to: isUpright ? CGPoint(x: 1, y: box.size.height) : CGPoint(x: box.size.width, y: 1))
            }
            path.stroke(hue == .gray ? theme.colors.tertiaryInk : hue.tint.ink, style: StrokeStyle(lineWidth: 2, lineCap: isDotted ? .round : .butt, dash: isDotted ? [1, 6] : [])).opacity(0.5)
            if isFlowing { Glint(path: path, part: isSecond.map { $0 ? 0.5...1 : 0...0.5 } ?? 0...1) }
        }
        .accessibilityHidden(true)
    }
}

/// Light that runs along a line, again and again. It is there only while something moves, and then it is all that is drawn anew.
private struct Glint: View {
    var path: Path
    /// Which part of the way this path is.
    var part: ClosedRange<Double> = 0...1
    @ReduceMotion private var reduceMotion
    private static let takes = 1.3

    var body: some View {
        if !reduceMotion {
            TimelineView(.animation(minimumInterval: 1 / 60)) { now in
                let share = now.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.takes) / Self.takes * 1.35, long = part.upperBound - part.lowerBound
                let (from, to) = ((share - 0.35 - part.lowerBound) / long, (share - part.lowerBound) / long)
                path.trimmedPath(from: min(max(from, 0), 1), to: min(max(to, 0), 1)).stroke(Hue.blue.tint.ink, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            .transition(.opacity).allowsHitTesting(false)
        }
    }
}

/// From the line to a lane, level at both ends.
private struct Bend: Shape {
    var from: CGPoint
    var to: CGPoint

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(from.y, to.y) }
        set { (from.y, to.y) = (newValue.first, newValue.second) }
    }

    func path(in _: CGRect) -> Path {
        let middle = (from.x + to.x) / 2
        return Path {
            $0.move(to: from)
            $0.addCurve(to: to, control1: CGPoint(x: middle, y: from.y), control2: CGPoint(x: middle, y: to.y))
        }
    }
}

/// An environment: what runs there, in which version, and what still waits for it.
private struct LaneCard: View {
    var lane: ChainLane
    /// The one that a version comes from.
    var before: ChainLane?
    var project: String
    var isKnown: Bool
    /// Without it, staging is not what is missed first.
    var hasProduction: Bool
    var at: Date
    var deploy: (DeployWish) -> Void
    @State private var showsAll = false
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    private static let most = 3

    private var isEmpty: Bool { lane.places.isEmpty && lane.apps.isEmpty }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous), places = showsAll || lane.places.count <= Self.most + 1 ? lane.places : Array(lane.places.prefix(Self.most))
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: lane.aim.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.secondaryInk).frame(width: 16).accessibilityHidden(true)
                Text(lane.aim.title).font(.app(.footnote, .semibold)).foregroundStyle(isEmpty ? theme.secondaryInk : theme.ink)
                Spacer(minLength: 6)
                trailing
            }
            ForEach(places, id: \.place.id) { each in NavigationLink(value: Place.deployed(each.place.id)) { line(each) }.buttonStyle(Pressable()) }
            ForEach(lane.apps, id: \.bundle) { each in NavigationLink(value: Place.release(each.bundle)) { line(each) }.buttonStyle(Pressable()) }
            if places.count < lane.places.count { Button { withAnimation(Moves.room) { showsAll = true } } label: { Text("\(lane.places.count - places.count) more").font(.app(.caption, .semibold)).foregroundStyle(theme.secondaryInk) }.buttonStyle(.plain).padding(.leading, 22) }
        }
        .padding(.horizontal, 11).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
        .background(isEmpty ? .clear : theme.ink.opacity(0.03), in: shape)
        .overlay { shape.strokeBorder(theme.ink.opacity(isEmpty ? 0.16 : 0.08), style: StrokeStyle(lineWidth: 1, dash: isEmpty ? [4, 3] : [])) }
    }

    @ViewBuilder
    private var trailing: some View {
        if isEmpty {
            if !isKnown { Text("Not read yet").font(.app(.caption)).foregroundStyle(theme.secondaryInk) } else if lane.aim == .staging, hasProduction, let repository = app.project(project)?.repositories.first?.repository {
                HelpButton(help: Help(repository: repository, task: .setUp, gap: "staging"), title: "Set it up", isProminent: false).font(.app(.caption, .semibold)).controlSize(.small)
            } else { Text("Not set up").font(.app(.caption)).foregroundStyle(theme.secondaryInk) }
        } else if let waiting = lane.waiting, waiting > 0, let place = lane.places.first?.place {
            // What is already tried out is what comes next.
            Button { deploy(DeployWish(repository: place.repository, environment: place.environment, version: before?.places.first { $0.place.repository == place.repository }?.place.version ?? "")) } label: {
                HStack(spacing: 4) {
                    Text("\(waiting) commits waiting").contentTransition(.numericText())
                    Image(systemName: "arrow.up.circle.fill").imageScale(.small)
                }
                .font(.app(.caption, .semibold)).foregroundStyle(Hue.blue.words).padding(.vertical, (Ground.reach - 15) / 2).contentShape(.rect)
            }
            // A finger finds more than the words, and nothing makes room for it.
            .buttonStyle(.plain).padding(.vertical, (15 - Ground.reach) / 2).help(Text("Deploy"))
        }
    }

    private func line(_ each: ChainPlace) -> some View {
        let place = each.place, sign = place.sign
        return HStack(spacing: 7) {
            TechIcon(name: place.host.isEmpty ? "docker" : place.host, symbol: "globe", size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: place.label.isEmpty ? place.title : place.label).font(.app(.footnote, .medium).monospacedDigit()).foregroundStyle(theme.ink).contentTransition(.numericText())
                Text(verbatim: [place.service.isEmpty || place.label.isEmpty ? place.host.isEmpty ? place.machine : place.hostName : place.service, ago(place.at, at: at)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.app(.caption)).foregroundStyle(theme.secondaryInk)
            }
            Spacer(minLength: 4)
            if place.state == .deploying { Spinner(size: 14) } else if place.isIll || place.health == .slow { sign.font(.app(.caption, .medium)) } else { Dot(hue: sign.hue) }
        }
        .lineLimit(1).contentShape(.rect).accessibilityElement(children: .combine).accessibilityValue(sign.words)
    }

    private func line(_ each: ChainApp) -> some View {
        HStack(spacing: 7) {
            TechIcon(name: each.stop.station == .store || each.stop.station == .review ? "appstore" : "testflight", symbol: "bag", size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: each.stop.version.isEmpty ? each.name : each.stop.version).font(.app(.footnote, .medium).monospacedDigit()).foregroundStyle(theme.ink)
                Text(each.stop.words).font(.app(.caption)).foregroundStyle(theme.secondaryInk)
            }
            Spacer(minLength: 4)
            Dot(hue: each.stop.standing.hue)
        }
        .lineLimit(1).contentShape(.rect).accessibilityElement(children: .combine)
    }
}

/// Beneath the picture: what is wrong or missing first, and who can do something about it.
private struct ChainStep: View {
    var link: ChainLink
    var project: String
    var at: Date
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    private var repository: String { link.repository.isEmpty ? app.project(project)?.repositories.first?.repository ?? "" : link.repository }

    var body: some View {
        let helper = link.run.flatMap { app.helper(on: $0, in: link.repository) } ?? (link.state == .absent ? app.helpers.value?.first { $0.repository == repository && $0.task == .setUp && $0.about == link.kind.gap } : nil)
        VStack(alignment: .leading, spacing: 10) {
            Between(inset: 0)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: link.state == .broken ? "exclamationmark.circle.fill" : "circle.dashed").foregroundStyle(link.state == .broken ? Hue.red.words : theme.secondaryInk).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    link.reason.font(.app(.callout, .semibold)).foregroundStyle(theme.ink)
                    if !link.detail.isEmpty { Text(verbatim: link.detail).font(.code(.caption)).foregroundStyle(theme.secondaryInk).lineLimit(2) }
                    if link.state == .broken, let since = link.since { Text(verbatim: ago(since, at: at)).font(.app(.caption)).foregroundStyle(theme.secondaryInk) }
                }
                Spacer(minLength: Space.gap)
                if helper == nil { step.font(.app(.footnote, .semibold)) }
            }
            if let helper { HelperRow(helper: helper).rows() }
        }
    }

    @ViewBuilder
    private var step: some View {
        if link.state == .absent, let gap = link.kind.gap { HelpButton(help: Help(repository: repository, task: .setUp, gap: gap), isProminent: false) } else if let fault = link.fault, fault.who == .again, let run = link.run {
            RunAgain(repository: link.repository, run: run).buttonStyle(.quiet)
        } else if let run = link.mends { HelpButton(help: Help(repository: link.repository, task: .mend, run: run), isProminent: false) } else if link.fault?.kind == .billing {
            Link(destination: URL(string: "https://github.com/settings/billing")!) { Label("Open billing", systemImage: "creditcard") }.buttonStyle(.quiet)
        } else if let way = link.way(in: project) { NavigationLink(value: way) { Label("Look at it", systemImage: "arrow.right") }.buttonStyle(.quiet) }
    }
}

/// The same way in one line of a list: a mark for each part, and the one that is broken stands out.
struct ChainRow: View {
    var chain: Chain
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        NavigationLink(value: Place.project(chain.project, .ops)) {
            Row(title: Text(verbatim: chain.project), way: .on) { if let project = app.project(chain.project) { ProjectTile(project) } } detail: {
                Group { if chain.state == .broken, let link = chain.pressing { link.reason.foregroundStyle(Hue.red.words) } else { Text(chain.state.title) } }.oneLine()
            } end: { line } under: {}
        }
        .buttonStyle(Pressable())
    }

    /// The parts that any project has.
    private var kinds: [ChainKind] { let there = Set(app.chains.flatMap { $0.links.map(\.kind) }); return ChainKind.allCases.filter(there.contains) }

    /// Each part in a place of its own, so that those of all projects stand under each other.
    private var line: some View {
        let kinds = kinds
        return HStack(spacing: 0) {
            ForEach(kinds, id: \.self) { kind in
                let link = chain.links.first { $0.kind == kind }
                let isLoud = link?.state == .broken && link?.isBehind == false, size: CGFloat = link == nil ? 0 : isLoud ? 11 : 7
                let way = Rectangle().fill(theme.ink.opacity(link == nil || link?.isBehind == true ? 0.1 : 0.22)).frame(height: 1.5)
                HStack(spacing: 0) {
                    way.opacity(kind == kinds.first ? 0 : 1)
                    if let link {
                        let isThere = link.state != .absent, hue = link.isBehind && link.state != .broken ? Hue.gray : link.state.hue
                        Circle().fill(isThere ? hue.tint.ink : .clear).overlay { if !isThere { Circle().strokeBorder(theme.colors.tertiaryInk, lineWidth: 1) } }
                            .frame(width: size, height: size).opacity(link.isBehind ? 0.45 : 1)
                            .symbolEffect(.pulse, isActive: link.state == .moving).help(Text(link.kind.title))
                    }
                    way.opacity(kind == kinds.last ? 0 : 1)
                }
                .frame(width: 15, height: 13)
            }
        }
        .accessibilityElement().accessibilityLabel(chain.sign.words)
    }
}
