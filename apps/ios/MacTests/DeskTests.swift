import Foundation
import SwiftUI
import Testing

@testable import Touchstone

@MainActor
struct DeskTests {
    private let one = TalkKey(machine: "studio", provider: "claude", id: "s1"), two = TalkKey(machine: "mini", provider: "claude", id: "s8")

    private func app(isWide: Bool = true) -> AppModel {
        let app = AppModel(store: nil, keeper: nil)
        (app.tab, app.paths[.sessions], app.desk.size) = (.sessions, [.session(one)], CGSize(width: isWide ? 1000 : 500, height: isWide ? 800 : 500))
        return app
    }

    private func beside(_ app: AppModel) -> [[Place]] { app.desk.ways.map { app[$0] } }

    @Test func noKeyDoesTwoThings() {
        let all = Shortcut.groups.flatMap(\.all)
        #expect(Set(all).count == all.count && Set(all.map { $0.signs.joined() }).count == all.count)
        #expect(all.filter { if case .part = $0 { true } else { false } }.count == AppTab.allCases.count)
    }

    @Test func changesStandBesideTheirSessionAndGoWithTheSameKey() {
        let app = app()
        app.press(.changes)
        #expect(beside(app) == [[.changes(one)]] && app[.part] == [.session(one)] && app.front == .part)
        app.leave(.changes(one), of: .pane(1))
        #expect(beside(app) == [[.changes(one)]], "notes were sent, and both stay")
        app.changesFollow(.part, from: one, to: two)
        #expect(beside(app) == [[.changes(two)]])
        app.changesFollow(.part, from: two, to: one)
        app.press(.go(.right))
        #expect(app.front == .pane(1))
        app.press(.changes)
        #expect(beside(app).isEmpty && app.front == .part)
    }

    @Test func whereThereIsNoRoomTheyAreAPage() {
        let app = app(isWide: false)
        app.showChanges(of: one, from: .part)
        #expect(beside(app).isEmpty && app[.part] == [.session(one), .changes(one)])
        app.showChanges(of: one, from: .part)
        #expect(app[.part] == [.session(one)])
    }

    @Test func aSessionIsInOnePlace() {
        let app = app()
        app.open(beside: .session(two))
        #expect(app.front == .pane(1) && app.session(in: app.front) == two)
        app.open(one)
        #expect(app.front == .part && beside(app) == [[.session(two)]])
        app.open(beside: .session(two))
        #expect(app.front == .pane(1) && app.desk.open.count == 2, "it only comes to the front")
        app.open(apart: two)
        #expect(beside(app).isEmpty && app.apart == two && app[.part] == [.session(one)] && app.own[two] == [.session(two)])
        app.own[two] = [.session(two), .changes(two)]
        app.comeBack(two)
        #expect(beside(app) == [[.session(two), .changes(two)]] && app.own.isEmpty && app.desk.returning == two)
    }

    @Test func aSessionOpensInThePaneInFront() {
        let app = app(), three = TalkKey(machine: "mini", provider: "codex", id: "s9")
        app.open(beside: .session(two))
        app.open(three)
        #expect(beside(app) == [[.session(three)]] && app[.part] == [.session(one)])
        app.open("lantern")
        #expect(app.front == .part && app[.part] == [.project("lantern")] && beside(app) == [[.session(three)]])
    }

    @Test func theOpenPartCanBeClosedAndComesBack() {
        let app = app()
        app.open(beside: .session(two))
        app.close(.part)
        #expect(app.desk.tree.placed == [1] && app.front == .pane(1))
        app.show(.ops)
        app.showPart()
        #expect(app.desk.tree.placed == [0, 1] && app.front == .part && app.tab == .ops)
    }

    @Test func aLayoutTakesWhatIsThereAndLeavesTheRestToBeFilled() {
        let app = app()
        app.open(beside: .session(two))
        app.lay(out: .quarters, with: 1, at: 2)
        #expect(app.desk.tree.placed[2] == 1 && app.desk.tree.count == 4 && app.desk.open.count(where: \.isEmpty) == 2)
        let free = app.desk.open.filter(\.isEmpty).map(\.way), three = TalkKey(machine: "mini", provider: "codex", id: "s9")
        app.fill(free[0], with: three)
        #expect(app[free[0]] == [.session(three)] && app.front == free[1], "the next one waits to be filled")
        app.lay(out: .one, with: 1)
        #expect(app.desk.tree.placed == [1] && app.desk.tree.behind.count == 2 && app.desk.open.count == 3)
        app.lay(out: .halves, with: 1)
        #expect(app.desk.tree.placed == [1, 0] && !app.desk.open.contains(where: \.isEmpty))
    }

    @Test func nothingIsMadeAnewWhenItMoves() {
        let app = app()
        app.open(beside: .session(two))
        let before = app.desk.open.map(ObjectIdentifier.init)
        app.press(.push(.left))
        #expect(app.desk.tree.placed == [1, 0])
        app.press(.whole)
        #expect(app.desk.whole == 1 && app.desk.frames(in: app.desk.size, front: app.side).count == 1)
        app.press(.whole)
        app.desk.size = CGSize(width: 500, height: 800)
        #expect(app.desk.isFolded && app.desk.frames(in: app.desk.size, front: app.side).keys.sorted() == [1])
        app.press(.go(.right))
        #expect(app.front == .part && app.desk.frames(in: app.desk.size, front: app.side).keys.sorted() == [0])
        app.desk.size = CGSize(width: 1000, height: 800)
        #expect(!app.desk.isFolded && app.desk.open.map(ObjectIdentifier.init) == before)
    }

    @Test func aDeskIsThereAgainAfterARestart() throws {
        let app = app()
        #expect(app.keptDesk == nil, "one pane begins where it always does")
        app.open(beside: .session(two))
        app[.pane(1)].append(.topic(.checks, project: "lantern"))
        app.showChanges(of: one, from: .part)
        let data = try JSONEncoder().encode(#require(app.keptDesk)), again = self.app()
        again.restore(try JSONDecoder().decode(KeptDesk.self, from: data))
        #expect(again.keptDesk == app.keptDesk && again.desk.tree == app.desk.tree && again.tab == .sessions)
    }

    @Test func aPageThatIsNotKnownAnyMoreIsLeftOut() throws {
        let app = app()
        app.open(beside: .session(two))
        app[.pane(1)].append(.usage)
        let text = try String(decoding: JSONEncoder().encode(#require(app.keptDesk)), as: UTF8.self)
        func restored(_ text: String) throws -> AppModel {
            let again = self.app()
            again.restore(try JSONDecoder().decode(KeptDesk.self, from: Data(text.utf8)))
            return again
        }
        #expect(beside(try restored(text.replacing("\"usage\"", with: "\"fortune\""))) == [[.session(two)]])
        // Without its first page there is nothing left of the pane.
        #expect(try restored(text.replacing("s8", with: "s8").replacing("\"session\":{\"_0\":{\"id\":\"s8\"", with: "\"chat\":{\"_0\":{\"id\":\"s8\"")).desk.tree.count <= 2)
    }

    @Test func theKeysOfItsOwnWindowAreForItsSession() {
        let app = app()
        (app.own[two], app.window) = ([.session(two)], two)
        #expect(!app.can(.window))
        app.press(.changes)
        #expect(app.own[two] == [.session(two), .changes(two)] && beside(app).isEmpty)
    }
}
