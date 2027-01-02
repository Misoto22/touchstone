import CoreGraphics
import Foundation

/// Where panes lie: rows and columns in each other, each part with its share. It is a value, and knows nothing of what is in a pane.
struct PaneTree: Codable, Equatable {
    /// Beside each other, or below each other.
    enum Axis: String, Codable { case across, down
        var other: Axis { self == .across ? .down : .across }
    }

    indirect enum Node: Codable, Equatable {
        case pane(Int)
        case split(Axis, [Part])
    }

    struct Part: Codable, Equatable { var share: Double, node: Node }

    enum Edge: String, Codable, CaseIterable { case left, right, up, down
        var axis: Axis { self == .left || self == .right ? .across : .down }
        var isFirst: Bool { self == .left || self == .up }
    }

    /// Where a pane can go.
    enum Spot: Hashable {
        /// A half of another pane, all of its place, or a side of the whole desk.
        case beside(Int, Edge), on(Int), edge(Edge)
    }

    static let most = 6
    /// What a page can still be read and written in.
    static let least = CGSize(width: 340, height: 260)

    private(set) var root: Node
    /// Open panes for which the layout has no place. They come back into the next one that is free.
    private(set) var behind: [Int] = []

    init(_ root: Node = .pane(0), behind: [Int] = []) { (self.root, self.behind) = (root, behind) }

    /// Those that have a place, in the order in which one reads.
    var placed: [Int] { root.panes }
    var all: [Int] { placed + behind }
    var count: Int { placed.count }
    func has(_ id: Int) -> Bool { all.contains(id) }
}

// MARK: what changes it

extension PaneTree {
    /// Takes the half of a pane, its place, or a side of the desk. One that is there already moves. What loses its place waits behind.
    /// Nil where that is not possible, or would change nothing.
    func putting(_ id: Int, _ spot: Spot) -> PaneTree? {
        var tree = self
        switch spot {
        case .on(let other):
            guard other != id, placed.contains(other) else { return nil }
            if placed.contains(id) { tree.root = root.renamed { $0 == id ? other : $0 == other ? id : $0 } } else {
                tree.root = root.renamed { $0 == other ? id : $0 }
                tree.behind = [other] + behind.filter { $0 != id }
            }
        case .beside(let other, let edge):
            guard other != id, placed.contains(other) else { return nil }
            tree.take(id)
            tree.root = tree.root.replacing(other) { .split(edge.axis, edge.isFirst ? [.init(share: 0.5, node: .pane(id)), .init(share: 0.5, node: $0)] : [.init(share: 0.5, node: $0), .init(share: 0.5, node: .pane(id))]) }.plain
        case .edge(let edge):
            guard placed != [id] else { return nil }
            tree.take(id)
            // As much as each of those it stands in a line with.
            let others = if case .split(edge.axis, let parts) = tree.root { parts.count } else { 1 }, mine = Part(share: 1 / Double(others + 1), node: .pane(id)), rest = Part(share: 1 - mine.share, node: tree.root)
            tree.root = Node.split(edge.axis, edge.isFirst ? [mine, rest] : [rest, mine]).plain
        }
        return tree.count <= Self.most && tree != self ? tree : nil
    }

    /// Gone. Its room goes to one that waits behind, and else to those it stood in a line with. The last one stays.
    mutating func close(_ id: Int) {
        if behind.contains(id) { return behind.removeAll { $0 == id } }
        guard placed.contains(id) else { return }
        if let next = behind.first {
            behind.removeFirst()
            root = root.renamed { $0 == id ? next : $0 }
        } else if count > 1 { take(id) }
    }

    mutating func share(of line: Line, _ share: Double) { root = root.sharing(line.path[...], line.index, share) }

    /// All parts in the line with this one are as large as each other.
    mutating func even(_ line: Line) { root = root.evened(line.path[...]) }

    private mutating func take(_ id: Int) {
        behind.removeAll { $0 == id }
        if let left = root.without(id) { root = left.plain }
    }

    /// Puts these in this order into the places of a layout. What finds none waits behind.
    static func arranged(_ layout: PaneLayout, _ ids: [Int]) -> PaneTree {
        PaneTree(layout.node.renamed { ids[$0] }, behind: Array(ids.dropFirst(layout.count)))
    }
}

// MARK: where everything lies

extension PaneTree {
    /// Between two parts of a split.
    struct Line: Hashable, Identifiable {
        /// The parts that lead to the split, and which of its lines it is.
        var path: [Int], index: Int
        /// How the parts lie that it is between.
        var axis: Axis
        /// What the split takes, and where in that the two parts begin and end.
        var whole: CGRect
        var from: CGFloat, to: CGFloat, at: CGFloat
        /// As near as it can come to both ends.
        var range: ClosedRange<CGFloat>
        var id: [Int] { path + [index] }
        /// What is drawn of it.
        var rect: CGRect { axis == .across ? CGRect(x: at, y: whole.minY, width: 1, height: whole.height) : CGRect(x: whole.minX, y: at, width: whole.width, height: 1) }
        var start: CGFloat { axis == .across ? whole.minX : whole.minY }
        var length: CGFloat { axis == .across ? whole.width : whole.height }
    }

    func frames(in space: CGRect) -> [Int: CGRect] {
        var found: [Int: CGRect] = [:]
        root.walk(space, []) { node, frame, _ in if case .pane(let id) = node { found[id] = frame } }
        return found
    }

    func lines(in space: CGRect) -> [Line] {
        var found: [Line] = []
        root.walk(space, []) { node, frame, path in
            guard case .split(let axis, let parts) = node else { return }
            let places = Node.places(of: parts, axis, frame)
            for index in parts.indices.dropLast() {
                let (one, next) = (places[index], places[index + 1])
                let from = axis == .across ? one.minX : one.minY, to = axis == .across ? next.maxX : next.maxY, at = axis == .across ? next.minX : next.minY
                let low = from + parts[index].node.least(axis), high = to - parts[index + 1].node.least(axis)
                found.append(Line(path: path, index: index, axis: axis, whole: frame, from: from, to: to, at: at, range: low <= high ? low...high : at...at))
            }
        }
        return found
    }

    /// Everything in it is at least as large as it has to be.
    func fits(_ size: CGSize) -> Bool { root.least(.across) <= size.width && root.least(.down) <= size.height }

    /// The next one on that side, which is the one that has the longest edge in common with it.
    func neighbour(of id: Int, _ edge: Edge) -> Int? {
        let all = frames(in: CGRect(x: 0, y: 0, width: 10_000, height: 10_000))
        guard let mine = all[id] else { return nil }
        func common(_ other: CGRect) -> CGFloat {
            let gap: CGFloat = switch edge {
            case .left: other.maxX - mine.minX
            case .right: other.minX - mine.maxX
            case .up: other.maxY - mine.minY
            case .down: other.minY - mine.maxY
            }
            guard abs(gap) < 2 else { return 0 }
            return edge.axis == .across ? min(other.maxY, mine.maxY) - max(other.minY, mine.minY) : min(other.maxX, mine.maxX) - max(other.minX, mine.minX)
        }
        // Of two that are as good, the one that is read first.
        var best: Int?, most: CGFloat = 1
        for other in placed where other != id {
            let length = common(all[other] ?? .zero)
            if length > most { (best, most) = (other, length) }
        }
        return best
    }

    /// Where a key moves it: past the next one on that side, and at the end of the desk along all of it.
    func spot(pushing id: Int, _ edge: Edge) -> Spot? {
        if let other = neighbour(of: id, edge) { return .on(other) }
        return putting(id, .edge(edge)) == nil ? nil : .edge(edge)
    }
}

// MARK: one node

extension PaneTree.Node {
    typealias Axis = PaneTree.Axis
    typealias Part = PaneTree.Part

    var panes: [Int] { switch self { case .pane(let id): [id]; case .split(_, let parts): parts.flatMap(\.node.panes) } }

    func renamed(_ name: (Int) -> Int) -> Self {
        switch self {
        case .pane(let id): .pane(name(id))
        case .split(let axis, let parts): .split(axis, parts.map { Part(share: $0.share, node: $0.node.renamed(name)) })
        }
    }

    fileprivate func replacing(_ id: Int, by make: (Self) -> Self) -> Self {
        switch self {
        case .pane(let mine): mine == id ? make(self) : self
        case .split(let axis, let parts): .split(axis, parts.map { Part(share: $0.share, node: $0.node.replacing(id, by: make)) })
        }
    }

    /// Nil: nothing is left.
    fileprivate func without(_ id: Int) -> Self? {
        switch self {
        case .pane(let mine): return mine == id ? nil : self
        case .split(let axis, let parts):
            if let at = parts.firstIndex(where: { $0.node == .pane(id) }) {
                var left = parts
                left.remove(at: at)
                // What was even stays so. Otherwise the one beside it gets the room, from which it mostly came.
                if parts.allSatisfy({ abs($0.share - parts[0].share) < 0.01 }) { for place in left.indices { left[place].share = 1 / Double(left.count) } } else { left[max(at - 1, 0)].share += parts[at].share }
                return .split(axis, left)
            }
            return .split(axis, parts.map { Part(share: $0.share, node: $0.node.without(id) ?? $0.node) })
        }
    }

    /// A split of one part is that part, and one in another of the same kind is a part of it.
    var plain: Self {
        guard case .split(let axis, let parts) = self else { return self }
        let flat = parts.flatMap { part -> [Part] in
            let node = part.node.plain
            if case .split(axis, let inner) = node { return inner.map { Part(share: $0.share * part.share, node: $0.node) } }
            return [Part(share: part.share, node: node)]
        }
        let sum = flat.reduce(0) { $0 + $1.share }
        return flat.count == 1 ? flat[0].node : .split(axis, flat.map { Part(share: $0.share / sum, node: $0.node) })
    }

    fileprivate func at(_ path: ArraySlice<Int>, _ change: (Axis, [Part]) -> [Part]) -> Self {
        guard case .split(let axis, var parts) = self else { return self }
        guard let next = path.first else { return .split(axis, change(axis, parts)) }
        guard parts.indices.contains(next) else { return self }
        parts[next].node = parts[next].node.at(path.dropFirst(), change)
        return .split(axis, parts)
    }

    /// The line stands at this share of the whole split. Only the two parts beside it change.
    fileprivate func sharing(_ path: ArraySlice<Int>, _ index: Int, _ share: Double) -> Self {
        at(path) { _, parts in
            guard parts.indices.contains(index + 1) else { return parts }
            var parts = parts
            let before = parts[..<index].reduce(0) { $0 + $1.share }, both = parts[index].share + parts[index + 1].share
            parts[index].share = min(max(share - before, 0.02), both - 0.02)
            parts[index + 1].share = both - parts[index].share
            return parts
        }
    }

    fileprivate func evened(_ path: ArraySlice<Int>) -> Self { at(path) { _, parts in parts.map { Part(share: 1 / Double(parts.count), node: $0.node) } } }

    fileprivate func least(_ axis: Axis) -> CGFloat {
        switch self {
        case .pane: axis == .across ? PaneTree.least.width : PaneTree.least.height
        case .split(axis, let parts): parts.reduce(0) { $0 + $1.node.least(axis) }
        case .split(_, let parts): parts.map { $0.node.least(axis) }.max() ?? 0
        }
    }

    /// On whole points, and none of them smaller than it may be as long as there is room for all.
    fileprivate static func places(of parts: [Part], _ axis: Axis, _ frame: CGRect) -> [CGRect] {
        let length = axis == .across ? frame.width : frame.height, leasts = parts.map { $0.node.least(axis) }
        var sizes = parts.map { $0.share * length }
        if leasts.reduce(0, +) <= length {
            // The ones that are too small take it from those that have some to spare.
            for _ in parts {
                let lack = zip(sizes, leasts).reduce(0) { $0 + max($1.1 - $1.0, 0) }, spare = zip(sizes, leasts).reduce(0) { $0 + max($1.0 - $1.1, 0) }
                guard lack > 0.5, spare > 0 else { break }
                sizes = zip(sizes, leasts).map { $0 < $1 ? $1 : $0 - ($0 - $1) * lack / spare }
            }
        }
        var at: CGFloat = 0
        return sizes.enumerated().map { place, size in
            let from = at.rounded(), to = place == sizes.count - 1 ? length : (at + size).rounded()
            at += size
            return axis == .across ? CGRect(x: frame.minX + from, y: frame.minY, width: to - from, height: frame.height) : CGRect(x: frame.minX, y: frame.minY + from, width: frame.width, height: to - from)
        }
    }

    fileprivate func walk(_ frame: CGRect, _ path: [Int], _ tell: (Self, CGRect, [Int]) -> Void) {
        tell(self, frame, path)
        guard case .split(let axis, let parts) = self else { return }
        for (place, part) in zip(Self.places(of: parts, axis, frame), parts).enumerated() { part.1.node.walk(part.0, path + [place], tell) }
    }
}

// MARK: what was kept

extension PaneTree {
    /// As it can be used, of what was written down once: without those that are not known any more. Nil where nothing is left of it.
    func sound(knowing known: Set<Int>) -> PaneTree? {
        guard root.isSound else { return nil }
        var tree = self, seen: Set<Int> = []
        tree.behind = []
        for id in placed where !known.contains(id) { tree.root = tree.root.without(id)?.plain ?? .split(.across, []) }
        guard !tree.placed.isEmpty, tree.count <= Self.most, tree.placed.allSatisfy({ seen.insert($0).inserted }) else { return nil }
        tree.behind = behind.filter { known.contains($0) && seen.insert($0).inserted }
        return tree
    }
}

extension PaneTree.Node {
    fileprivate var isSound: Bool {
        guard case .split(_, let parts) = self else { return true }
        return parts.count > 1 && parts.allSatisfy { $0.share.isFinite && $0.share > 0 && $0.node.isSound }
    }
}

/// The ways in which a desk can be parted at once, as Windows has them.
enum PaneLayout: String, CaseIterable, Identifiable {
    case one, halves, third, columns, stacked, quarters

    var id: Self { self }
    var count: Int { node.panes.count }

    /// With the number of each place in it.
    var node: PaneTree.Node {
        func parts(_ axis: PaneTree.Axis, _ all: (Double, PaneTree.Node)...) -> PaneTree.Node { .split(axis, all.map { .init(share: $0.0, node: $0.1) }) }
        func half(_ one: Int, _ next: Int) -> PaneTree.Node { parts(.down, (0.5, .pane(one)), (0.5, .pane(next))) }
        return switch self {
        case .one: .pane(0)
        case .halves: parts(.across, (0.5, .pane(0)), (0.5, .pane(1)))
        case .third: parts(.across, (1 / 3, .pane(0)), (2 / 3, .pane(1)))
        case .columns: parts(.across, (1 / 3, .pane(0)), (1 / 3, .pane(1)), (1 / 3, .pane(2)))
        case .stacked: parts(.across, (0.5, .pane(0)), (0.5, half(1, 2)))
        case .quarters: parts(.across, (0.5, half(0, 1)), (0.5, half(2, 3)))
        }
    }
}
