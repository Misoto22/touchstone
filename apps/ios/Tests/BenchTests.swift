import SwiftUI
import Testing
import simd

@testable import Touchstone

/// What the moving pictures and the maps are laid out from. None of it needs a screen.
struct BenchTests {
    private static let inks = Inks(page: .one, pale: .one, line: .one, dark: .zero, tint: .one, soft: .one, good: .one, goodSoft: .one, bad: .one, shade: 0.2)

    @Test(arguments: Activity.allCases)
    func everySceneHasSomethingToShowAtAnyMoment(_ activity: Activity) {
        for share in [nil, 0, 0.5, 1] as [Double?] {
            var empty = 0
            for moment in stride(from: 0.0, to: 30, by: 0.13) {
                let pieces = BenchView.laid(activity, inks: Self.inks, time: moment, share: share).ordered
                if pieces.isEmpty { empty += 1 }
                #expect(pieces.count <= BenchPainter.most, "\(activity) at \(moment)")
                #expect(pieces.allSatisfy { $0.middle.sum().isFinite && $0.turn.sum().isFinite && $0.half.min() >= 0 && abs(simd_length($0.turn) - 1) < 0.01 }, "\(activity) at \(moment)")
                // What lets something through comes after all that does not.
                let clear = pieces.map { $0.colour.w < 1 }
                #expect(clear == clear.filter { !$0 } + clear.filter { $0 })
            }
            // Between the end of a turn and the next beginning there may be nothing for a moment.
            #expect(empty <= 4)
        }
    }

    @Test func aMapGivesEachAsMuchRoomAsItTakes() {
        let amounts = [6.0, 3, 2, 1], room = CGRect(x: 0, y: 0, width: 300, height: 100)
        let places = Tiling.places(for: amounts, in: room.size, gap: 0)
        #expect(places.count == amounts.count)
        for (amount, place) in zip(amounts, places) {
            #expect(abs(place.width * place.height - amount / 12 * 30000) < 1)
            #expect(room.insetBy(dx: -0.01, dy: -0.01).contains(place))
        }
        for (index, place) in places.enumerated() { #expect(places.dropFirst(index + 1).allSatisfy { let both = $0.intersection(place); return both.isNull || both.width * both.height < 0.01 }) }
    }

    @Test func aMapOfNothingIsEmpty() {
        #expect(Tiling.places(for: [], in: CGSize(width: 10, height: 10), gap: 2).isEmpty)
    }
}
