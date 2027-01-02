import SwiftUI
import simd

/// A slab on the bench: with round corners and a soft edge, of any size and turned in any way.
struct Piece {
    /// As the shader reads it: the middle and how round the corners are, half the size and how soft the edge is, how it is turned, and its colour.
    var middle: SIMD4<Float>
    var half: SIMD4<Float>
    var turn: SIMD4<Float>
    var colour: SIMD4<Float>
}

/// The colours of a scene, as light: none of them lets through what lies under it.
struct Inks: Equatable {
    /// A page, what lies about, a line on it, and what is dark.
    var page: SIMD3<Float>
    var pale: SIMD3<Float>
    var line: SIMD3<Float>
    var dark: SIMD3<Float>
    var tint: SIMD3<Float>
    var soft: SIMD3<Float>
    var good: SIMD3<Float>
    var goodSoft: SIMD3<Float>
    var bad: SIMD3<Float>
    /// How dark a shadow is.
    var shade: Float
}

/// Lays out a scene, piece by piece. Lengths are those of the field: 320 wide, 124 high, and the middle of its floor is nought.
struct Bench {
    private(set) var pieces: [Piece] = []
    let inks: Inks
    /// Seconds, which go on.
    let time: Double
    /// How far the work is, where that is known.
    let share: Double?
    /// Everything that is put down goes through these.
    private var shift = SIMD3<Double>()
    private var spin = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
    private var size = 1.0
    private var clear = 1.0

    init(inks: Inks, time: Double, share: Double?) { (self.inks, self.time, self.share) = (inks, time, share) }

    // MARK: Time

    /// How far a turn of so many seconds is, from 0 to 1, and how many went before.
    func turn(_ seconds: Double, after delay: Double = 0) -> (part: Double, count: Int) {
        let turns = (time - delay) / seconds, whole = turns.rounded(.down)
        return (turns - whole, Int(whole))
    }

    /// The part of a stretch that has gone by, slow at both ends.
    func ease(_ part: Double, from start: Double = 0, to end: Double = 1) -> Double {
        let x = min(max((part - start) / (end - start), 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// Past its mark and back, as something that lands.
    func land(_ part: Double, from start: Double, to end: Double) -> Double {
        let x = min(max((part - start) / (end - start), 0), 1) - 1
        return 1 + 2.4 * x * x * x + 1.4 * x * x
    }

    /// A number between 0 and 1 that is always the same for the same place.
    func chance(_ seed: Int) -> Double {
        let x = sin(Double(seed) * 12.9898) * 43758.5453
        return x - x.rounded(.down)
    }

    // MARK: Pieces

    /// - Parameter size: Across, up and deep.
    mutating func slab(_ at: SIMD3<Double>, _ size: SIMD3<Double>, round: Double = 3, edge: Double = 1, _ colour: SIMD3<Float>, clear: Double = 1, turn: simd_quatd? = nil) {
        let clear = clear * self.clear, half = size / 2 * self.size
        guard clear > 0.004, half.min() > 0.01 else { return }
        let corner = min(round * self.size, half.x, half.z), soft = min(edge * self.size, half.y, corner)
        let middle = shift + spin.act(at * self.size), turn = (spin * (turn ?? simd_quatd(ix: 0, iy: 0, iz: 0, r: 1))).vector
        pieces.append(
            Piece(
                middle: SIMD4(SIMD3<Float>(middle), Float(corner)), half: SIMD4(SIMD3<Float>(half), Float(soft)), turn: SIMD4<Float>(turn), colour: SIMD4(colour, Float(min(clear, 1)))))
    }

    mutating func ball(_ at: SIMD3<Double>, _ radius: Double, _ colour: SIMD3<Float>, clear: Double = 1) {
        slab(at, SIMD3(repeating: radius * 2), round: radius, edge: radius, colour, clear: clear)
    }

    /// Round and straight, from one place to another.
    mutating func rail(from: SIMD3<Double>, to: SIMD3<Double>, _ width: Double, _ colour: SIMD3<Float>, clear: Double = 1) {
        let way = to - from, long = simd_length(way)
        guard long > 0.01 else { return ball(from, width / 2, colour, clear: clear) }
        slab((from + to) / 2, SIMD3(long + width, width, width), round: width / 2, edge: width / 2, colour, clear: clear, turn: simd_quatd(from: SIMD3(1, 0, 0), to: way / long))
    }

    /// A tick that lies flat, drawn as far as it has come.
    mutating func tick(_ at: SIMD3<Double>, _ size: Double, _ colour: SIMD3<Float>, drawn: Double = 1, clear: Double = 1) {
        let a = at + SIMD3(-size, 0, 0), b = at + SIMD3(-size * 0.25, 0, size * 0.75), c = at + SIMD3(size, 0, -size * 0.7), width = size * 0.42
        if drawn > 0 { rail(from: a, to: a + (b - a) * min(drawn * 3, 1), width, colour, clear: clear) }
        if drawn > 1.0 / 3 { rail(from: b, to: b + (c - b) * min((drawn - 1.0 / 3) * 1.5, 1), width, colour, clear: clear) }
    }

    /// What is laid out in there is moved, turned, made smaller or fades as one.
    mutating func group(at: SIMD3<Double> = .zero, turn: simd_quatd? = nil, scale: Double = 1, clear: Double = 1, _ lay: (inout Bench) -> Void) {
        let before = (shift, spin, size, self.clear)
        shift += spin.act(at * size)
        if let turn { spin = spin * turn }
        size *= max(scale, 0.0001)
        self.clear *= clear
        lay(&self)
        (shift, spin, size, self.clear) = before
    }

    /// Those that let something through come last, or they would hide what is behind them.
    var ordered: [Piece] { pieces.filter { $0.colour.w >= 1 } + pieces.filter { $0.colour.w < 1 } }
}

extension simd_quatd {
    /// Turned about a line, by degrees.
    static func about(_ x: Double = 0, _ y: Double = 0, _ z: Double = 0, by degrees: Double) -> simd_quatd { simd_quatd(angle: degrees * .pi / 180, axis: simd_normalize(SIMD3(x, y, z))) }
    /// As a page that stands up and looks at whoever is in front of it, leaning back a little.
    static func upright(leaning: Double = 14) -> simd_quatd { about(1, by: 90 - leaning) }
}
