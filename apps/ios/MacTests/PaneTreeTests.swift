import CoreGraphics
import Foundation
import Testing

@testable import Touchstone

struct PaneTreeTests {
    private let space = CGRect(x: 0, y: 0, width: 1200, height: 800)
    private func frames(_ tree: PaneTree) -> [Int: CGRect] { tree.frames(in: space) }

    @Test func aPaneTakesTheHalfItIsPutInto() throws {
        let two = try #require(PaneTree().putting(1, .beside(0, .right)))
        #expect(frames(two) == [0: CGRect(x: 0, y: 0, width: 600, height: 800), 1: CGRect(x: 600, y: 0, width: 600, height: 800)])
        let three = try #require(two.putting(2, .beside(1, .up)))
        #expect(frames(three)[2] == CGRect(x: 600, y: 0, width: 600, height: 400) && frames(three)[1]?.minY == 400)
        #expect(three.placed == [0, 2, 1])
        #expect(two.putting(1, .beside(0, .right)) == nil, "it is there already")
        #expect(two.putting(1, .beside(1, .left)) == nil && two.putting(3, .on(9)) == nil)
    }

    @Test func aSideOfTheDeskIsTakenAlongAllOfIt() throws {
        let rows = try #require(PaneTree().putting(1, .beside(0, .down)))
        let tree = try #require(rows.putting(2, .edge(.left)))
        #expect(frames(tree)[2] == CGRect(x: 0, y: 0, width: 600, height: 800))
        // One more of the same kind is as wide as the others.
        let wider = try #require(tree.putting(3, .edge(.right)))
        #expect(frames(wider)[3] == CGRect(x: 800, y: 0, width: 400, height: 800) && frames(wider)[2]?.width == 400)
    }

    @Test func theMiddleSwapsOrReplaces() throws {
        let two = try #require(PaneTree().putting(1, .beside(0, .right)))
        #expect(two.putting(0, .on(1))?.placed == [1, 0])
        let other = try #require(two.putting(5, .on(1)))
        #expect(other.placed == [0, 5] && other.behind == [1])
    }

    @Test func whatClosesLeavesItsRoom() throws {
        var tree = PaneTree(PaneLayout.stacked.node)
        tree.close(2)
        #expect(frames(tree)[1] == CGRect(x: 600, y: 0, width: 600, height: 800))
        tree.close(0)
        #expect(tree == PaneTree(.pane(1)))
        tree.close(1)
        #expect(tree.placed == [1], "the last one stays")
        // A half that was parted once more is a half again.
        let thirds = try #require(PaneTree(PaneLayout.halves.node).putting(2, .beside(1, .right)))
        var back = thirds
        back.close(2)
        #expect(back == PaneTree(PaneLayout.halves.node))
        var even = PaneTree(PaneLayout.columns.node)
        even.close(0)
        #expect(frames(even)[1]?.width == 600)
    }

    @Test func whatWaitsBehindComesIntoWhatIsFree() {
        var tree = PaneTree.arranged(.halves, [3, 1, 2, 0])
        #expect(tree.placed == [3, 1] && tree.behind == [2, 0])
        tree.close(3)
        #expect(tree.placed == [2, 1] && tree.behind == [0])
        tree.close(0)
        #expect(tree.behind.isEmpty && tree.placed == [2, 1])
    }

    @Test func thereAreNoMoreThanSix() throws {
        var tree = PaneTree()
        for id in 1..<PaneTree.most { tree = try #require(tree.putting(id, .edge(.right))) }
        #expect(tree.count == 6 && tree.putting(6, .edge(.right)) == nil && tree.putting(6, .beside(0, .up)) == nil)
        #expect(tree.putting(6, .on(2))?.count == 6 && tree.putting(5, .beside(0, .up))?.count == 6)
    }

    @Test func aLineMovesOnlyWhatIsBesideIt() throws {
        var tree = PaneTree(PaneLayout.columns.node)
        let lines = tree.lines(in: space)
        #expect(lines.map(\.at) == [400, 800] && lines[0].range == 340...460)
        tree.share(of: lines[0], 450 / 1200)
        #expect(frames(tree).mapValues(\.width) == [0: 450, 1: 350, 2: 400])
        tree.even(lines[0])
        #expect(frames(tree).mapValues(\.width) == [0: 400, 1: 400, 2: 400])
        // Deeper in: the line between the two that are below each other.
        var stacked = PaneTree(PaneLayout.stacked.node)
        let inner = try #require(stacked.lines(in: space).first { $0.axis == .down })
        #expect(inner.path == [1] && inner.rect == CGRect(x: 600, y: 400, width: 600, height: 1))
        stacked.share(of: inner, 0.625)
        #expect(frames(stacked)[1]?.height == 500 && frames(stacked)[0]?.height == 800)
    }

    @Test func nothingIsSmallerThanItMayBeWhereThereIsRoom() {
        let tree = PaneTree(.split(.across, [.init(share: 0.1, node: .pane(0)), .init(share: 0.9, node: .pane(1))]))
        #expect(frames(tree)[0]?.width == PaneTree.least.width)
        #expect(tree.fits(CGSize(width: 680, height: 260)) && !tree.fits(CGSize(width: 679, height: 800)))
        let quarters = PaneTree(PaneLayout.quarters.node)
        #expect(quarters.fits(CGSize(width: 680, height: 520)) && !quarters.fits(CGSize(width: 1200, height: 519)))
    }

    @Test(arguments: PaneLayout.allCases) func aLayoutFillsTheDesk(_ layout: PaneLayout) {
        let frames = frames(.arranged(layout, Array(0..<6)))
        #expect(frames.count == layout.count && frames.values.reduce(0) { $0 + $1.width * $1.height } == space.width * space.height)
        #expect(PaneTree(layout.node).root.plain == layout.node)
    }

    @Test func keysFindTheNextOneAndMoveThere() {
        let tree = PaneTree(PaneLayout.stacked.node)
        #expect(tree.neighbour(of: 0, .right) == 1 && tree.neighbour(of: 2, .left) == 0 && tree.neighbour(of: 2, .up) == 1 && tree.neighbour(of: 1, .right) == nil)
        #expect(tree.spot(pushing: 1, .down) == .on(2))
        // At the end of the desk it goes along all of it, and then no further.
        #expect(tree.spot(pushing: 1, .right) == .edge(.right) && tree.spot(pushing: 0, .left) == nil)
    }

    @Test func whatWasKeptIsReadOrLeftAlone() throws {
        let tree = PaneTree(PaneLayout.stacked.node, behind: [4])
        let back = try JSONDecoder().decode(PaneTree.self, from: JSONEncoder().encode(tree))
        #expect(back == tree && back.sound(knowing: [0, 1, 2, 4]) == tree)
        #expect(back.sound(knowing: [0, 2]) == PaneTree(PaneLayout.halves.node.renamed { $0 * 2 }))
        #expect(back.sound(knowing: []) == nil)
        #expect(PaneTree(.split(.across, [.init(share: 1, node: .pane(0))])).sound(knowing: [0]) == nil)
        #expect(PaneTree(.split(.across, [.init(share: -1, node: .pane(0)), .init(share: 2, node: .pane(1))])).sound(knowing: [0, 1]) == nil)
        #expect(PaneTree(.split(.across, [.init(share: 0.5, node: .pane(1)), .init(share: 0.5, node: .pane(1))])).sound(knowing: [1]) == nil)
    }
}
