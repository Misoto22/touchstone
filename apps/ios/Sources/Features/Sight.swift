import MisotoMotion
import SwiftUI

/// Which stretches of a session are drawn: those in sight and some around them, however long it is. All others only keep their
/// place, by the height that they had, or that they may have.
///
/// A lazy stack does the same, but puts its last rows in the wrong place when it starts at the bottom, and makes what it needs in one
/// picture. Here it is one stretch with each.
@MainActor @Observable
final class Sight {
    private(set) var all: [TalkPart] = []
    private(set) var drawn = 0..<0
    /// What the others take, before and after those.
    private(set) var above: CGFloat = 0
    private(set) var below: CGFloat = 0
    /// Where the last one drawn ends, while it is not known how tall the first ones are. They grow upwards then, into the room above, and
    /// nothing that is seen moves for it.
    private(set) var end: CGFloat?
    /// Something comes above what is seen, which is to stay where it is.
    private(set) var isHeld = false

    /// Two pages show it, each at another place, so all of it is drawn.
    @ObservationIgnored var isWhole = false {
        didSet {
            guard isWhole != oldValue else { return }
            work?.cancel()
            idle?.cancel()
            (work, isHeld, isLeaping) = (nil, false, false)
            if isWhole { place(0..<all.count) } else { look(at: top, height) }
        }
    }

    /// What is said now stands below, and the same in here is not drawn.
    @ObservationIgnored weak var flowing: Flowing?
    @ObservationIgnored private var heights: [String: CGFloat] = [:]
    /// Of those that nobody has seen. They change only while the page is held, since everything below them moves.
    @ObservationIgnored private var guesses: [String: CGFloat] = [:]
    /// How much taller the stretches are than they were thought to be.
    @ObservationIgnored private var thought: CGFloat = 1
    @ObservationIgnored private var seen: CGFloat = 1
    @ObservationIgnored private var guessed: CGFloat = 1
    @ObservationIgnored private var top: CGFloat = 0
    @ObservationIgnored private var height: CGFloat = 900
    @ObservationIgnored private var work: Task<Void, Never>?
    /// Somebody goes to another place, and what was seen until now does not count.
    @ObservationIgnored private var isLeaping = false

    /// Only what is seen, and a little around it.
    @ObservationIgnored private var isNarrow = false

    /// Draws more around, a little at a time, while nobody moves the page.
    @ObservationIgnored private var idle: Task<Void, Never>?

    /// In screens: how far around is drawn at once, how far when there is time for it, and how far away it is let go. Who scrolls slowly is to
    /// find it drawn already. But whatever is there is gone through again with each picture, and who flings the page pays for all of it.
    private static let around: CGFloat = 1.25, far: CGFloat = 3, away: CGFloat = 4
    /// What is drawn with one picture, in points.
    private static let once: CGFloat = 240

    var shown: ArraySlice<TalkPart> { all[drawn] }

    func put(_ new: [TalkPart]) {
        guard new != all else { return }
        let first = drawn.isEmpty ? nil : all[drawn.lowerBound].id, last = drawn.isEmpty ? nil : all[drawn.upperBound - 1].id, wasAtEnd = drawn.upperBound == all.count
        settle()
        all = new
        if isWhole { return place(0..<new.count) }
        let from = first.flatMap { id in new.firstIndex { $0.id == id } }, to = last.flatMap { id in new.lastIndex { $0.id == id } }
        guard let from, let to, from <= to else { return place(around(end: new.count)) }
        // What is before them is the same as it was, or the page is held.
        if from != drawn.lowerBound { above = exact(from) }
        place(from..<(wasAtEnd ? new.count : to + 1), isExact: false)
    }

    /// The end of it, as it is opened with.
    func rewind() {
        work?.cancel()
        idle?.cancel()
        (work, isHeld, isLeaping) = (nil, false, false)
        place(around(end: all.count))
    }

    func measure(_ id: String, _ height: CGFloat) {
        guard heights[id] != height else { return }
        if heights[id] == nil, let stretch = all[drawn].first(where: { $0.id == id }) { (seen, thought) = (seen + height - stretch.gap, thought + stretch.guess) }
        heights[id] = height
    }

    /// The page shows this part of the session now.
    func look(at top: CGFloat, _ height: CGFloat) {
        guard height > 0, !isWhole else { return }
        (self.top, self.height) = (top, height)
        idle?.cancel()
        guard work == nil, !isLeaping else { return }
        guard next(Self.around) != nil else { return rest() }
        work = Task {
            while !Task.isCancelled, !isLeaping, let next = next(Self.around) {
                await draw(next)
                try? await Task.sleep(for: .milliseconds(8))
            }
            guard !Task.isCancelled else { return }
            work = nil
            // It may have moved on in the meantime.
            look(at: self.top, self.height)
        }
    }

    /// The page gets another width again and again, and what nobody sees would cost as much each time as what is seen.
    func narrow() {
        isNarrow = true
        guard !isWhole, !isLeaping, work == nil, !drawn.isEmpty else { return }
        idle?.cancel()
        settle()
        isHeld = false
        let from = top - height / 2, to = top + height * 1.5
        var at = above, lower = drawn.lowerBound
        while lower < drawn.upperBound - 1, at + tall(lower) <= from { at += tall(lower); lower += 1 }
        let begin = at
        var upper = lower
        while upper < drawn.upperBound, at < to || upper == lower { at += tall(upper); upper += 1 }
        guard lower..<upper != drawn else { return }
        above = begin
        place(lower..<upper, isExact: false)
    }

    func widen() {
        isNarrow = false
        look(at: top, height)
    }

    /// Something on the page was opened or closed, and that is to stay where it is.
    func opens() {
        guard !isWhole else { return }
        settle()
        guard work == nil else { return }
        idle?.cancel()
        isHeld = false
        rest(after: .seconds(1))
    }

    private func rest(after pause: Duration = .milliseconds(300)) {
        idle = Task {
            if isHeld {
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                isHeld = false
            }
            try? await Task.sleep(for: pause)
            while !Task.isCancelled, !isLeaping, !isNarrow, let next = next(Self.far) {
                await draw(next)
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled else { return }
            await correct()
            isHeld = false
        }
    }

    /// What is above takes as much room as it is thought to need, and what is seen stays where it is.
    private func correct() async {
        guessAgain()
        guard !drawn.isEmpty, abs(start - exact(drawn.lowerBound)) > 1 else { return }
        isHeld = true
        try? await Task.sleep(for: .milliseconds(16))
        guard !Task.isCancelled else { return }
        place(drawn)
        try? await Task.sleep(for: .milliseconds(60))
    }

    private func draw(_ next: Range<Int>) async {
        for _ in 0..<6 where !isMeasured { try? await Task.sleep(for: .milliseconds(8)) }
        guard !Task.isCancelled else { return }
        if next.lowerBound < drawn.lowerBound, next.upperBound > drawn.lowerBound {
            let more = (next.lowerBound..<drawn.lowerBound).reduce(0) { $0 + tall($1) }
            if next.lowerBound > 0, start - more > height, flowing?.isOn != true {
                end = start + (drawn.lowerBound..<next.upperBound).reduce(0) { $0 + tall($1) }
                return place(next, isExact: false)
            }
            if !isHeld {
                // The page has to know before it lays them out.
                isHeld = true
                try? await Task.sleep(for: .milliseconds(16))
                // And it may be another page by then.
                guard !Task.isCancelled, next.lowerBound < drawn.lowerBound, next.upperBound <= drawn.upperBound else { return }
            }
            guessAgain()
            return place(next)
        }
        settle()
        if next.lowerBound > drawn.lowerBound, next.lowerBound < drawn.upperBound {
            above += (drawn.lowerBound..<next.lowerBound).reduce(0) { $0 + tall($1) }
            return place(next, isExact: false)
        }
        place(next, isExact: next.lowerBound != drawn.lowerBound)
    }

    private var isMeasured: Bool { flowing?.isOn == true || all[drawn].allSatisfy { heights[$0.id] != nil } }

    /// Where the first one that is drawn begins.
    private var start: CGFloat { end.map { end in drawn.reduce(end) { $0 - tall($1) } } ?? above }

    /// It is known how tall they are.
    private func settle() {
        guard end != nil else { return }
        (above, end) = (start, nil)
    }

    /// Draws a stretch and what is next to it, wherever it is. Gives whether it was drawn already.
    func leap(to id: String) -> Bool {
        guard let place = all.firstIndex(where: { $0.id == id }) else { return true }
        guard !drawn.contains(place) else { return true }
        isLeaping = true
        idle?.cancel()
        var from = place, to = place + 1, room = height
        while from > 0, room > 0 { from -= 1; room -= tall(from) }
        room = height
        while to < all.count, room > 0 { room -= tall(to); to += 1 }
        self.place(from..<to)
        return false
    }

    func landed() {
        isLeaping = false
        look(at: top, height)
    }

    // MARK: a long answer that was written letter by letter, and is to stand here now

    private var hasMuch: Bool { drawn.upperBound == all.count && drawn.count > Self.many && around(end: all.count).count < drawn.count / 2 }
    private static let many = 24

    /// Comes before `gather`: the page has to know that it stays where its end is.
    func awaitsMuch() async {
        guard hasMuch else { return }
        isHeld = true
        try? await Task.sleep(for: .milliseconds(16))
    }

    /// Draws only the end of it, and the rest as somebody goes there.
    func gather() {
        guard isHeld, work == nil, !isWhole else { return }
        if hasMuch { place(around(end: all.count)) }
        work = Task {
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            (isHeld, work) = (false, nil)
            look(at: top, height)
        }
    }

    private func tall(_ place: Int) -> CGFloat { let id = all[place].id; return heights[id] ?? guesses[id] ?? all[place].guess + all[place].gap }

    private func guessAgain() {
        let more = seen / thought
        guard abs(more / guessed - 1) > 0.05 else { return }
        guessed = more
        guesses = Dictionary(all.map { ($0.id, $0.guess * more + $0.gap) }) { $1 }
    }

    private func around(end: Int) -> Range<Int> {
        var from = end, room = height * 1.4
        while from > 0, room > 0 { from -= 1; room -= tall(from) }
        return from..<end
    }

    /// - Parameter isExact: Nobody sees now where they begin, or the page is held.
    private func place(_ new: Range<Int>, isExact: Bool = true) {
        if new != drawn { drawn = new }
        if isExact {
            let before = exact(new.lowerBound)
            if above != before { above = before }
            if end != nil { end = nil }
        }
        let after = (new.upperBound..<all.count).reduce(0) { $0 + tall($1) }
        if below != after { below = after }
    }

    private func exact(_ place: Int) -> CGFloat { (0..<place).reduce(0) { $0 + tall($1) } }

    /// What is to be drawn with the next picture. Nil: it is as it should be.
    private func next(_ around: CGFloat) -> Range<Int>? {
        guard !all.isEmpty else { return nil }
        func part(_ screens: CGFloat) -> Range<Int> {
            let from = top - height * screens, to = top + height * (1 + screens)
            var at = start, lower = drawn.lowerBound
            while lower > 0, at > from { lower -= 1; at -= tall(lower) }
            while lower < all.count - 1, at + tall(lower) <= from { at += tall(lower); lower += 1 }
            var upper = lower
            while upper < all.count, at < to || upper == lower { at += tall(upper); upper += 1 }
            return lower..<upper
        }
        let seen = part(0)
        guard !drawn.isEmpty, seen.lowerBound <= drawn.upperBound, seen.upperBound >= drawn.lowerBound else { return seen }
        let wanted = part(around), kept = part(Self.away)
        var (lower, upper) = (drawn.lowerBound, drawn.upperBound), room = Self.once
        if upper < wanted.upperBound {
            while upper < wanted.upperBound, room > 0 { room -= tall(upper); upper += 1 }
        } else if lower > wanted.lowerBound {
            while lower > wanted.lowerBound, room > 0 { lower -= 1; room -= tall(lower) }
        }
        // What is too far away goes with the same picture.
        (lower, upper) = (max(lower, min(kept.lowerBound, upper - 1)), min(upper, max(kept.upperBound, lower + 1)))
        return lower..<upper == drawn ? nil : lower..<upper
    }
}

/// The part of a session that is in sight.
struct StretchList: View {
    var reader: SessionReader
    /// It is at work, and its last steps are still going.
    var isBusy: Bool
    var finding: Lookup

    var body: some View {
        let sight = reader.sight, last = reader.passages.last?.id, hidden = reader.hiddenAnswer
        Column(above: sight.above, below: sight.below, end: sight.end) {
            ForEach(sight.shown.prefix { $0.passage != hidden }) { stretch in
                StretchView(stretch: stretch, isLatest: isBusy && stretch.passage == last, reader: reader, found: finding.found(in: stretch.id)).equatable()
                    .modifier(FadesIn(isNew: reader.isPlaced && reader.isNew(stretch.passage)))
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sight.measure(stretch.id, $0 + stretch.gap) }
                    .below(stretch.gap)
            }
        }
    }
}

/// Comes up out of the paper when it first shows, and moves nothing.
private struct FadesIn: ViewModifier {
    @State private var isThere: Bool
    @ReduceMotion private var reduceMotion

    /// What the page opens with is there at once.
    init(isNew: Bool) { _isThere = State(initialValue: !isNew) }

    func body(content: Content) -> some View {
        content.opacity(isThere || reduceMotion ? 1 : 0).onAppear { if !isThere { withAnimation(Moves.light) { isThere = true } } }
    }
}
