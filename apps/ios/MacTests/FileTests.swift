import Foundation
import Testing

@testable import Touchstone

@MainActor
struct FileTests {
    private let client = Client(server: Fixture.server, session: Fixture.session), folder = FilesOf.checkout(machine: "studio", folder: "/Users/me/code/lantern")

    /// A page that somebody writes on.
    private final class Paper: TextSurface {
        var words: String
        var selection = NSRange()
        init(_ words: String) { self.words = words }
        func mark(_: [NSRange]) {}
        func show(_: NSRange) {}
        func show(line _: Int) {}
        func put(_: String, in _: [NSRange]) {}
    }

    private func drafts() -> FileDrafts { FileDrafts(folder: .temporaryDirectory.appending(path: UUID().uuidString)) }

    @Test func aFileIsFoundByTheEndOfItsNameAndAskedForWhereThereAreSeveral() async {
        let shelf = FileShelf(drafts: nil), asked = FileKey(of: folder, path: "cart/item.ts"), file = shelf.file(asked)
        await file.read(client)
        shelf.settle(file, askedAs: asked)
        #expect(file.key.path == "web/cart/item.ts" && shelf.file(FileKey(of: folder, path: "web/cart/item.ts")) === file)
        let several = shelf.file(FileKey(of: folder, path: "page.tsx"))
        await several.read(client)
        #expect(several.places.count == 2 && several.about == nil)
    }

    @Test func whatIsNotSavedIsThereAgainAndGoesWhenItIsSaved() async throws {
        let drafts = drafts(), key = FileKey(of: folder, path: "Dockerfile"), paper = Paper("FROM node:26\n")
        let first = OpenFile(key: key, drafts: drafts)
        await first.read(client)
        first.surface = paper
        first.wrote()
        first.leave(paper)
        #expect(first.isEdited && first.surface == nil && first.words == paper.words)
        while drafts.read(key) == nil { try await Task.sleep(for: .milliseconds(5)) }
        let second = OpenFile(key: key, drafts: drafts)
        await second.read(client)
        #expect(second.isEdited && second.words == paper.words && !second.isBehind)
        try await second.save(client)
        #expect(!second.isEdited && second.text?.text == paper.words)
        while drafts.read(key) != nil { try await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func somebodyElseWasQuickerAndBothAreThere() async throws {
        let key = FileKey(of: folder, path: "web/cart/store.test.ts"), one = OpenFile(key: key, drafts: nil), other = OpenFile(key: key, drafts: nil), mine = Paper("mine\n"), theirs = Paper("theirs\n")
        await one.read(client)
        await other.read(client)
        (one.surface, other.surface) = (mine, theirs)
        other.wrote()
        try await other.save(client)
        one.wrote()
        try await one.save(client)
        #expect(one.isBehind && one.words == "mine\n" && one.text?.text == "theirs\n")
        try await one.save(client, isChosen: true)
        #expect(!one.isEdited && !one.isBehind)
    }

    @Test func aSecretComesAfterASecondTapAndIsNeverKept() async {
        let drafts = drafts(), key = FileKey(of: folder, path: ".env.local"), file = OpenFile(key: key, drafts: drafts)
        await file.read(client)
        #expect(file.about?.isHeld == true && file.text == nil && file.weight == 0)
        await file.mean(client)
        #expect(file.text != nil)
        let paper = Paper("PAYMENT_KEY=other\n")
        file.surface = paper
        file.wrote()
        file.leave(paper)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(file.isEdited && drafts.read(key) == nil)
    }

    @Test func pathsInWhatIsSaidLeadToTheirFiles() {
        func links(_ text: String) -> [FileMention] { PathLinks.linked((try? AttributedString(markdown: text)) ?? "").runs.compactMap { $0.link.flatMap(PathLinks.file) } }
        #expect(links("See `store.ts:42`, then web/cart/item.ts.").map(\.path) == ["store.ts", "web/cart/item.ts"])
        #expect(links("See `store.ts:42`").first?.line == 42)
        #expect(links("Run `pnpm test` and/or `cart`").isEmpty)
    }
}
