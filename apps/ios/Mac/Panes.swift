import MisotoMotion
import SwiftUI

/// One pane: the pages in it, and what they want in its head. The one with number 0 shows the open part of the app.
@MainActor @Observable
final class Pane: Identifiable {
    nonisolated let id: Int
    /// Beginning with the page that it was opened with. Empty: it waits for somebody to choose. The open part has its pages in the model.
    var pages: [Place]
    let bars = PaneBars()
    /// The changes of a session go with the pane that the session is in.
    @ObservationIgnored var goesWith: Way?
    /// Where it was drawn last. A hidden one keeps that, so that nothing in it is laid out anew.
    @ObservationIgnored var frame = CGRect.zero
    /// The size that its page has while a line is moved, which follows the pane some pictures later. Nil: the page has that of the pane.
    fileprivate(set) var laid: CGSize?
    /// The side that it comes from.
    @ObservationIgnored var comesFrom = PaneTree.Edge.right
    /// It was drawn before, or the desk begins with it.
    @ObservationIgnored var isThere: Bool

    init(id: Int, pages: [Place] = [], isThere: Bool = true) { (self.id, self.pages, self.isThere) = (id, pages, isThere) }
    var way: Way { Way(pane: id) }
    var isEmpty: Bool { id != 0 && pages.isEmpty }
}

extension Way {
    init(pane id: Int) { self = id == 0 ? .part : .pane(id) }
    /// Nil for a window of its own.
    var pane: Int? { switch self { case .part: 0; case .pane(let id): id; case .window: nil } }
}

/// The panes of the window with the sidebar. `Phone/Platform.swift` has one of the same name that holds none.
@MainActor @Observable
final class Panes {
    private(set) var tree = PaneTree()
    /// Every open one, by number, so that none is made anew when it only moves.
    private(set) var open = [Pane(id: 0)]
    /// The one that fills the desk for a moment.
    private(set) var whole: Int?
    /// The picture of the layouts is open at this one.
    var choosesLayout: Int?
    /// Comes back from its own window.
    var returning: TalkKey?
    /// On the screen, where a session was let go that gets a window of its own.
    @ObservationIgnored var opensAt: NSPoint?
    let carry = Carry()
    @ObservationIgnored private var follower: Follower?
    /// When a page was laid out last while a line is moved, and where the edges were in the picture before.
    @ObservationIgnored private var lastTurn = 0.0
    @ObservationIgnored private var lastEdges: [Int: CGRect] = [:]
    /// The long pages that are seen, which are to be short while they are laid out again and again.
    @ObservationIgnored var sights: () -> [Sight] = { [] }
    @ObservationIgnored private var narrowed: [Sight] = []
    @ObservationIgnored private var settling: Task<Void, Never>?
    /// What the window has for all of them.
    @ObservationIgnored var size = CGSize.zero
    /// How wide the sidebar is.
    var side: CGFloat
    /// An edge is in the hand, and everything goes with it at once instead of gliding there.
    @ObservationIgnored private(set) var isHeld = false
    @ObservationIgnored private let store: UserDefaults?
    @ObservationIgnored private var writes: Task<Void, Never>?
    private static let key = "desk.panes", sideKey = "side.width"

    init(store: UserDefaults? = nil) {
        self.store = store
        side = store?.object(forKey: Self.sideKey).flatMap { $0 as? Double }.map { min(max($0, Sidebar.least), Sidebar.most) } ?? Sidebar.width
    }

    func keepSide() { store?.set(Double(side), forKey: Self.sideKey) }

    subscript(id: Int) -> [Place] {
        get { self.pane(id)?.pages ?? [] }
        set { pane(id)?.pages = newValue }
    }

    func pane(_ id: Int) -> Pane? { open.first { $0.id == id } }
    /// Those beside the open part.
    var ways: [Way] { open.filter { $0.id != 0 }.map(\.way) }
    /// There is more than one.
    var isShared: Bool { open.count > 1 }

    /// The panes have no room beside each other, and lie over each other.
    var isFolded: Bool { isFolded(in: size) }
    func isFolded(in size: CGSize) -> Bool { !tree.fits(size) && open.count > 1 }

    /// What is seen, and where. The others stay as they were.
    func frames(in size: CGSize, front: Way) -> [Int: CGRect] {
        let space = CGRect(origin: .zero, size: size), only = whole ?? (isFolded(in: size) ? shown(front) : nil)
        let frames = only.map { [$0: space] } ?? tree.frames(in: space)
        for pane in open { if let frame = frames[pane.id] { pane.frame = frame } }
        return frames
    }

    /// Of panes that lie over each other, the one that is seen.
    func shown(_ front: Way) -> Int { front.pane.flatMap { tree.has($0) ? $0 : nil } ?? tree.placed[0] }

    /// Whether the panes would still be seen beside each other.
    func hasRoom(for tree: PaneTree?) -> Bool { tree.map { $0.fits(size) } ?? false }

    fileprivate func add(_ pages: [Place], goesWith: Way? = nil) -> Pane {
        let pane = Pane(id: (1...).first { id in !open.contains { $0.id == id } } ?? 1, pages: pages, isThere: false)
        pane.goesWith = goesWith
        open = (open + [pane]).sorted { $0.id < $1.id }
        return pane
    }

    fileprivate func set(_ tree: PaneTree) {
        (self.tree, whole) = (tree, nil)
        if open.contains(where: { !tree.has($0.id) }) { open.removeAll { !tree.has($0.id) } }
    }

    /// The open part may be closed, and is there again when one goes to it.
    fileprivate func bringPart() { if pane(0) == nil { open.insert(Pane(id: 0, isThere: false), at: 0) } }

    fileprivate func fill(_ id: Int?) { whole = id }

    /// While a line is moved.
    func share(of line: PaneTree.Line, _ share: Double) { tree.share(of: line, share) }
    func even(_ line: PaneTree.Line) { tree.even(line) }

    /// As at the first start.
    func clear() {
        (tree, open, whole, choosesLayout) = (PaneTree(), [Pane(id: 0)], nil, nil)
        writes?.cancel()
        store?.removeObject(forKey: Self.key)
    }
}

// MARK: while a line is moved

extension Panes {
    /// As tall as the bar of the window where it is one.
    static func head(at frame: CGRect) -> CGFloat { frame.minY == 0 ? 52 : 44 }
    static func page(in frame: CGRect) -> CGSize { CGSize(width: frame.width, height: max(frame.height - head(at: frame), 0)) }

    /// Points from one picture to the next.
    private static let slow: CGFloat = 1.5

    private var seen: [Pane] { whole.flatMap(pane).map { [$0] } ?? (isFolded ? [] : tree.placed.compactMap(pane)) }

    /// The edges of the panes go with the pointer in every picture. To lay out a page takes longer than a picture may, so while the hand
    /// moves fast the pages only go along. Where it goes slowly, one of them breaks its lines anew now and then: the edge is behind the hand by
    /// less than can be seen then. As soon as it stops all of them do, one for each picture.
    func hold(byHand: Bool = false) {
        isHeld = byHand
        Pinned.hold(carry.ground?.window)
        settling?.cancel()
        for pane in seen where pane.laid == nil { pane.laid = Self.page(in: pane.frame) }
        for sight in sights() where !narrowed.contains(where: { $0 === sight }) { narrowed.append(sight) }
        for sight in narrowed { sight.narrow() }
        follower?.stop()
        follower = carry.ground.map { Follower(beside: $0) { [weak self] in self?.goAlong() } }
    }

    private func goAlong() {
        Pinned.hold(carry.ground?.window)
        let now = CACurrentMediaTime(), edges = tree.frames(in: CGRect(origin: .zero, size: size))
        let step = edges.reduce(0) { most, edge in lastEdges[edge.key].map { max(most, abs($0.minX - edge.value.minX), abs($0.minY - edge.value.minY), abs($0.maxX - edge.value.maxX), abs($0.maxY - edge.value.maxY)) } ?? most }
        defer { lastEdges = edges }
        guard step == 0 || step < Self.slow && now - lastTurn > 0.12 else { return }
        if follow() { lastTurn = now }
    }

    /// Lays out the page that is furthest from the size of its pane. False: all of them have theirs.
    @discardableResult
    private func follow() -> Bool {
        let space = CGRect(origin: .zero, size: size), frames = whole.map { [$0: space] } ?? tree.frames(in: space)
        let off = seen.compactMap { pane -> (pane: Pane, page: CGSize, by: CGFloat)? in
            guard let laid = pane.laid, let page = frames[pane.id].map(Self.page), page != laid else { return nil }
            return (pane, page, abs(page.width - laid.width) + abs(page.height - laid.height))
        }
        guard let next = off.max(by: { $0.by < $1.by }) else { return false }
        next.pane.laid = next.page
        return true
    }

    func letGo() {
        isHeld = false
        follower?.stop()
        follower = nil
        settling?.cancel()
        // Those whose turn did not come yet, again one for each picture.
        settling = Task {
            let picture = Duration.milliseconds(9)
            while !Task.isCancelled, follow() {
                Pinned.hold(carry.ground?.window)
                try? await Task.sleep(for: picture)
            }
            if Task.isCancelled { return }
            for pane in open where pane.laid != nil { pane.laid = nil }
            for sight in narrowed { sight.widen() }
            narrowed = []
        }
    }

    /// Comes with every picture.
    @MainActor private final class Follower: NSObject {
        private var link: CADisplayLink?
        private let act: () -> Void

        init(beside view: NSView, act: @escaping () -> Void) {
            self.act = act
            super.init()
            link = view.displayLink(target: self, selector: #selector(step))
            link?.add(to: .main, forMode: .common)
        }

        @objc private func step() { act() }
        func stop() { link?.invalidate() }
    }
}

// MARK: what is done with them

extension AppModel {
    /// The pane that is seen where the keys go, whichever window is in front.
    private var inFront: Int { desk.shown(side) }

    /// The pages get their new sizes one after another, while the panes are on their way.
    private func rearrange(_ change: () -> Void) {
        desk.hold()
        withAnimation(Moves.room, change)
        desk.letGo()
    }

    /// Changes where panes lie, all of them with one movement. Which of them has the keys follows where that one is gone.
    private func arrange(_ tree: PaneTree, front: Int? = nil) {
        rearrange {
            desk.set(tree)
            if let front { side = Way(pane: front) } else if side.pane.map(tree.placed.contains) != true { side = Way(pane: tree.placed[0]) }
        }
    }

    /// A pane that shows this, as its page in front or as the one that it began with.
    func way(showing place: Place) -> Way? {
        let all = desk.open.map(\.way)
        return all.first { self[$0].last == place } ?? all.first { $0 != .part && self[$0].first == place }
    }

    /// To a pane, wherever it is. One that waits behind takes the place of the one in front.
    func go(to way: Way) {
        guard let id = way.pane, desk.tree.has(id) else { return }
        if !desk.tree.placed.contains(id), let tree = desk.tree.putting(id, .on(inFront)) { arrange(tree, front: id) } else {
            withAnimation(Moves.room) {
                side = way
                if desk.whole != nil { desk.fill(id) }
            }
        }
    }

    /// Opens a session where it is open already, or in the pane in front where that is one for sessions. False: it belongs to the open part.
    func takes(_ key: TalkKey) -> Bool {
        if let way = way(showing: .session(key)) {
            go(to: way)
            // Its changes may lie over it.
            if let at = self[way].firstIndex(of: .session(key)), at < self[way].count - 1 { self[way].removeSubrange((at + 1)...) }
            return true
        }
        guard case .pane(let id) = side, let pane = desk.pane(id) else { return false }
        switch pane.pages.first {
        case nil, .session, .project: pane.pages = [.session(key)]
        default: return false
        }
        return true
    }

    /// Where a new one goes beside this one: into the other half of it, and where that is too narrow into a half of what is there.
    private func spot(beside id: Int, for new: Int) -> PaneTree.Spot? {
        let next = desk.tree.neighbour(of: id, .right) ?? desk.tree.neighbour(of: id, .left)
        let all: [PaneTree.Spot] = [.beside(id, .right)] + (next.map { [.beside($0, .down)] } ?? []) + [.beside(id, .down)]
        return all.first { desk.hasRoom(for: desk.tree.putting(new, $0)) }
    }

    /// There is room for one more.
    var hasRoomBeside: Bool { desk.tree.has(inFront) && spot(beside: inFront, for: .max) != nil }

    /// Asked for by name, panes are to stand beside each other: where the window is too narrow for that, the sidebar makes room.
    func makeRoom(for layout: PaneLayout? = nil) {
        guard layout.map({ !PaneTree($0.node).fits(desk.size) }) ?? !hasRoomBeside, !UserDefaults.standard.bool(forKey: Sidebar.hidden) else { return }
        let before = desk.size
        desk.size.width += desk.side
        if layout.map({ PaneTree($0.node).fits(desk.size) }) ?? hasRoomBeside { UserDefaults.standard.set(true, forKey: Sidebar.hidden) } else { desk.size = before }
    }

    /// Stands beside what is in front. Where there is no room, it is the next page there.
    func open(beside place: Place) {
        let from = Way(pane: inFront)
        // The same page twice says nothing new.
        if self[from].last == place {
            guard from == .part || self[from].count > 1 else { return }
            self[from].removeLast()
        } else if let way = way(showing: place) { return go(to: way) }
        guard let spot = spot(beside: inFront, for: .max) else { return self[from].append(place) }
        add([place], at: spot)
    }

    @discardableResult
    private func add(_ pages: [Place], at spot: PaneTree.Spot, goesWith: Way? = nil, takesKeys: Bool = true) -> Way {
        withAnimation(Moves.room) { place(pages, at: spot, goesWith: goesWith, takesKeys: takesKeys) }
    }

    private func place(_ pages: [Place], at spot: PaneTree.Spot, goesWith: Way?, takesKeys: Bool) -> Way {
        let pane = desk.add(pages, goesWith: goesWith), before = side
        if case .beside(_, let edge) = spot { pane.comesFrom = edge } else if case .edge(let edge) = spot { pane.comesFrom = edge }
        guard let tree = desk.tree.putting(pane.id, spot) else {
            desk.set(desk.tree)
            return before
        }
        arrange(tree, front: takesKeys ? pane.id : before.pane)
        return pane.way
    }

    /// What a session changed, beside it where there is room, and gone again with the same button.
    func showChanges(of key: TalkKey, from way: Way) {
        if let there = pane(beginningWith: .changes(key)) { return close(there) }
        if self[way].last == .changes(key) || !attach([.changes(key)], to: way) { turnChanges(of: key, in: way) }
    }

    /// The pane that was opened with this page.
    func pane(beginningWith place: Place) -> Way? { desk.open.first { $0.id != 0 && $0.pages.first == place }?.way }

    /// The pane that files stand in beside this one.
    func filesPane(of way: Way) -> Way? { desk.open.first { $0.goesWith == way && $0.pages.first?.isOfFiles == true }?.way }

    /// Puts pages beside this one, which keeps the keys. False: there is no room.
    func attach(_ pages: [Place], to way: Way) -> Bool {
        guard let id = way.pane, let spot = spot(beside: id, for: .max) else { return false }
        add(pages, at: spot, goesWith: way, takesKeys: false)
        return true
    }

    /// The panes of changes and files that stand with this one show those of the session that is in it now.
    func changesFollow(_ way: Way, from before: TalkKey?, to now: TalkKey?) {
        guard let before, let now else { return }
        for pane in desk.open where pane.goesWith == way {
            if pane.pages.first == .changes(before) { pane.pages = [.changes(now)] }
            if pane.pages.first == .files(.session(talk: before)) { pane.pages = [.files(.session(talk: now))] }
        }
    }

    /// The last one stays.
    func close(_ way: Way) {
        guard let id = way.pane, desk.isShared else { return }
        let next = PaneTree.Edge.allCases.lazy.compactMap { self.desk.tree.neighbour(of: id, $0) }.first
        var tree = desk.tree
        let waits = tree.behind.first
        tree.close(id)
        let isPlaced = desk.tree.placed.contains(id)
        arrange(tree, front: way == side ? (isPlaced ? waits : nil) ?? next : nil)
    }

    /// A pane that is there already goes to another place.
    func move(_ id: Int, to spot: PaneTree.Spot) {
        guard let tree = desk.tree.putting(id, spot) else { return }
        arrange(tree, front: id)
    }

    func push(_ edge: PaneTree.Edge) {
        let id = inFront
        if !desk.isShared {
            // As in Windows: it takes that half, and the other one can be filled.
            add([], at: .edge(edge.opposite), takesKeys: false)
        } else if let spot = desk.tree.spot(pushing: id, edge), desk.isFolded || desk.hasRoom(for: desk.tree.putting(id, spot)) { move(id, to: spot) }
    }

    func step(to edge: PaneTree.Edge) {
        let id = inFront
        // Panes that lie over each other are gone through in their order.
        let next: Int? = if desk.isFolded || desk.whole != nil {
            desk.tree.all.firstIndex(of: id).map { at in
                let all = desk.tree.all
                return all[(at + (edge.isFirst ? all.count - 1 : 1)) % all.count]
            }
        } else { desk.tree.neighbour(of: id, edge) }
        guard let next else { return }
        go(to: Way(pane: next))
        writesIn = side
    }

    /// Fills the desk, and goes back to its place.
    func fillDesk(_ way: Way? = nil) {
        let id = way?.pane ?? inFront
        rearrange {
            side = Way(pane: id)
            desk.fill(desk.whole == nil && desk.isShared ? id : nil)
        }
    }

    /// Parts the desk in this way, with one pane at a place that was pointed at. Those that wait behind come first into what is free, and
    /// what is free then offers the latest sessions.
    func lay(out layout: PaneLayout, with id: Int, at place: Int = 0) {
        rearrange { parts(layout, with: id, at: place) }
    }

    private func parts(_ layout: PaneLayout, with id: Int, at place: Int) {
        let empty = Set(desk.open.filter(\.isEmpty).map(\.id)), others = desk.tree.all.filter { $0 != id && !empty.contains($0) }
        var all = others
        all.insert(id, at: min(place, all.count))
        while all.count < layout.count { all.append(desk.add([]).id) }
        // Where there were too few for the place that was pointed at.
        if let at = all.firstIndex(of: id), at != place, place < all.count { all.swapAt(at, place) }
        arrange(.arranged(layout, all), front: id)
    }

    /// A session goes into a place that is free, and then to the next one of those.
    func fill(_ way: Way, with key: TalkKey) {
        if let there = self.way(showing: .session(key)), let id = there.pane, let mine = way.pane, let tree = desk.tree.putting(id, .on(mine)) {
            arrange(tree)
            // It left its own place free, or there was none.
            if desk.tree.behind.contains(mine) { close(way) }
        } else { self[way] = [.session(key)] }
        withAnimation(Moves.room) { side = desk.open.first { $0.isEmpty && desk.tree.placed.contains($0.id) }?.way ?? way }
    }

    /// A session is put somewhere on the desk.
    func put(_ key: TalkKey, _ spot: PaneTree.Spot) {
        let pages = own[key] ?? [.session(key)]
        if own[key] != nil { desk.returning = key }
        if own[key] == nil, let id = way(showing: .session(key))?.pane, desk.tree.has(id) { return move(id, to: spot) }
        if case .on(let id) = spot {
            if id == 0 { (tab, paths[.sessions]) = (.sessions, pages) } else { self[.pane(id)] = pages }
            go(to: Way(pane: id))
        } else { add(pages, at: spot) }
        own[key] = nil
    }

    /// Out of its own window, to the pane in front or beside it.
    func comeBack(_ key: TalkKey) {
        makeRoom()
        put(key, spot(beside: inFront, for: .max) ?? .on(inFront))
    }

    /// A session gets a window of its own, and is no longer in this one.
    func open(apart key: TalkKey) {
        for pane in desk.open where pane.id != 0 && pane.pages.first == .session(key) {
            own[key] = pane.pages
            if desk.isShared { close(pane.way) }
        }
        if desk.tree.has(0), let at = paths[tab]?.firstIndex(of: .session(key)) { paths[tab]?.removeSubrange(at...) }
        apart = key
    }

    /// Somebody went to a part of the app while none of it was to be seen.
    func showPart() {
        guard !desk.tree.has(0) else { return }
        let front = side.pane.flatMap { desk.tree.placed.contains($0) ? $0 : nil } ?? desk.tree.placed[0]
        withAnimation(Moves.room) {
            desk.bringPart()
            desk.pane(0)?.comesFrom = .left
            let beside = desk.tree.putting(0, .edge(.left))
            if let tree = desk.hasRoom(for: beside) ? beside : desk.tree.putting(0, .on(front)) { arrange(tree, front: 0) }
        }
    }
}

extension PaneTree.Edge { var opposite: Self { switch self { case .left: .right; case .right: .left; case .up: .down; case .down: .up } } }

// MARK: over a restart

/// What is written down of a desk with more than one pane.
struct KeptDesk: Codable, Equatable {
    struct Pane: Codable, Equatable {
        var id: Int
        var pages: [Place]
        var goesWith: Int?

        init(id: Int, pages: [Place], goesWith: Int?) { (self.id, self.pages, self.goesWith) = (id, pages, goesWith) }

        /// A page that this version does not know ends the way there.
        init(from decoder: any Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            (id, goesWith, pages) = (try box.decode(Int.self, forKey: .id), try? box.decodeIfPresent(Int.self, forKey: .goesWith), [])
            var list = try box.nestedUnkeyedContainer(forKey: .pages)
            while !list.isAtEnd, let page = try? list.decode(Place.self) { pages.append(page) }
        }
    }

    var tree: PaneTree, panes: [Pane], tab: String, front: Int
}

extension Panes {
    fileprivate func write(_ kept: KeptDesk?) {
        guard let store else { return }
        writes?.cancel()
        // A line that is moved says it with every picture.
        writes = Task {
            guard (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
            if let kept, let data = try? JSONEncoder().encode(kept) { store.set(data, forKey: Self.key) } else { store.removeObject(forKey: Self.key) }
        }
    }

    fileprivate var written: KeptDesk? { store?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(KeptDesk.self, from: $0) } }

    fileprivate func take(_ tree: PaneTree, _ panes: [Pane]) { (self.tree, open) = (tree, panes.sorted { $0.id < $1.id }) }
}

extension AppModel {
    /// Nil where there is one pane only: the app begins with its first page then, as always.
    var keptDesk: KeptDesk? {
        guard desk.isShared else { return nil }
        return KeptDesk(tree: desk.tree, panes: desk.open.map { .init(id: $0.id, pages: self[$0.way], goesWith: $0.goesWith?.pane) }, tab: tab.rawValue, front: side.pane ?? 0)
    }

    func keepDesk() { desk.write(keptDesk) }

    func restoreDesk() { if client != nil, let kept = desk.written { restore(kept) } }

    func restore(_ kept: KeptDesk) {
        // A pane of which no page is known any more is gone. One that waited to be filled need not wait again.
        let panes = kept.panes.filter { $0.id == 0 || !$0.pages.isEmpty }
        guard let tree = kept.tree.sound(knowing: Set(panes.map(\.id))) else { return }
        if let part = panes.first(where: { $0.id == 0 }), let tab = AppTab(rawValue: kept.tab) { (self.tab, paths[tab]) = (tab, part.pages) }
        desk.take(tree, panes.filter { tree.has($0.id) }.map { kept in
            let pane = Pane(id: kept.id, pages: kept.id == 0 ? [] : kept.pages)
            pane.goesWith = kept.goesWith.map(Way.init(pane:))
            return pane
        })
        side = Way(pane: tree.placed.contains(kept.front) ? kept.front : tree.placed[0])
    }
}
