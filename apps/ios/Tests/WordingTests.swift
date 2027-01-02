import Foundation
import Testing

@testable import Touchstone

/// What somebody writes to an agent: completing, long texts, what was said before, and what stays.
@MainActor
struct WordingTests {
    private func wanted(_ text: String) -> Hints.Wanted? { Hints.wanted(in: text, at: text.endIndex) }
    private func type(_ text: String, in wording: Wording) { wording.write(text, caret: text.utf16.count) }

    @Test func aCommandStandsOnlyAtTheBeginning() {
        #expect(wanted("/com")?.words == "com")
        #expect(wanted("/")?.kind == .command)
        #expect(wanted("look /com") == nil)
        #expect(wanted("/usr/local") == nil)
        #expect(wanted("/compact now") == nil)
    }

    @Test func aFileStandsWhereAWordBegins() {
        #expect(wanted("look at @src/ca")?.words == "src/ca")
        #expect(wanted("@")?.kind == .file)
        #expect(wanted("mail me@example") == nil)
        #expect(wanted("看看 @购物")?.words == "购物")
    }

    @Test func theBestCommandIsTheFirst() {
        let all = ["review-copy", "recompact", "code-review", "compact"].map { TalkCommand(name: $0, about: "", hint: "") }
        #expect(Hints.fitting(all, "comp").map(\.name) == ["compact", "recompact"])
        #expect(Hints.fitting(all, "review").map(\.name) == ["review-copy", "code-review"])
        #expect(Hints.fitting(all, "").count == 4)
    }

    @Test func whatIsChosenTakesThePlaceOfItsLetters() {
        let wording = Wording()
        type("see @cart", in: wording)
        wording.take(.file("src/Cart.tsx"))
        #expect(wording.text == "see @src/Cart.tsx " && wording.caret == 18)
        type("see @how", in: wording)
        wording.take(.file("docs/how it works.md"))
        #expect(wording.text == #"see @"docs/how it works.md" "#)
        type("@doc", in: wording)
        wording.take(.file("docs/"))
        #expect(wording.text == "@docs/")
    }

    @Test func aLongTextStandsBesideTheWords() async {
        let wording = Wording(), long = String(repeating: "log line\n", count: 300)
        type("See this: . Why?", in: wording)
        type("See this: \(long). Why?", in: wording)
        for _ in 0..<20 where wording.pasted.isEmpty { await Task.yield() }
        #expect(wording.text == "See this: . Why?" && wording.pasted.map(\.text) == [long])
        #expect(wording.takeOut() == "See this: . Why?\n\n" + long)
        #expect(wording.text.isEmpty && wording.pasted.isEmpty)
    }

    @Test func whatWasNotTakenComesBackBeforeWhatWasWrittenSince() {
        let wording = Wording()
        type("first", in: wording)
        #expect(wording.takeOut() == "first")
        type("second", in: wording)
        wording.comesBack()
        #expect(wording.text == "first\nsecond")
        #expect(wording.takeOut() != nil)
        wording.wasTaken()
        #expect(wording.kept.isEmpty)
    }

    @Test func upBringsBackWhatWasSaid() {
        let wording = Wording(), said = { ["latest", "older"] }
        #expect(!wording.recall(-1, of: said))
        #expect(wording.recall(1, of: said) && wording.text == "latest")
        #expect(wording.recall(1, of: said) && wording.text == "older")
        #expect(wording.recall(1, of: said) && wording.text == "older")
        #expect(wording.recall(-1, of: said) && wording.text == "latest")
        #expect(wording.recall(-1, of: said) && wording.text.isEmpty)
        type("mine", in: wording)
        #expect(!wording.recall(1, of: said) && wording.text == "mine")
    }

    @Test func whatIsWrittenStaysUntilItIsSent() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let key = TalkKey(machine: "studio", provider: "claude", id: "s1"), drafts = Drafts(folder: folder)
        type("half a thought", in: drafts.of(key))
        type("for a new one", in: drafts.of(Drafts.new))
        drafts.keep()
        let later = Drafts(folder: folder)
        #expect(later.of(key).text == "half a thought" && later.of(Drafts.new).text == "for a new one")
        _ = later.of(key).takeOut()
        later.of(key).wasTaken()
        later.keep()
        #expect(Drafts(folder: folder).of(key).text.isEmpty)
        later.forget()
        #expect(Drafts(folder: folder).of(Drafts.new).text.isEmpty)
    }
}
