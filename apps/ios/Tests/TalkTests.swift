import CoreGraphics
import Foundation
import Testing

@testable import Touchstone

private let client = Client.made

struct TalkTests {
    @Test func whatWasDoneInOneGoStandsTogether() throws {
        let passages = Passage.passages(
            of: try items(
                #"""
                [{"kind": "user", "text": "Mend it"}, {"kind": "tool", "id": "a", "tool": "Read", "text": "door.py"},
                 {"kind": "tool", "id": "b", "tool": "Bash", "text": "pytest"}, {"kind": "ended", "id": "a", "ok": true},
                 {"kind": "ended", "id": "b", "ok": false}, {"kind": "text", "text": "It hangs."}, {"kind": "invented-later"},
                 {"kind": "tool", "id": "c", "tool": "Edit", "text": "door.py"}]
                """#))
        guard passages.count == 4, case .asked(_, "Mend it", _, _, _) = passages[0], case .did(_, let first) = passages[1], case .said(_, "It hangs.") = passages[2],
            case .did(_, let last) = passages[3]
        else { Issue.record("\(passages)"); return }
        #expect(first.map(\.ok) == [true, false])
        #expect(last.map(\.ok) == [nil], "it goes on")
    }

    @Test func picturesStandForTheirMarks() throws {
        func told(_ item: String) throws -> (String, Passage.Images)? {
            guard case .asked(_, let text, _, _, let images)? = Passage.passages(of: try items("[\(item)]")).first else { return nil }
            return (text, images)
        }
        let picture = #"{"id": "7-0-ab", "width": 640, "height": 480, "type": "image/png"}"#
        let one = try #require(try told(#"{"kind": "user", "text": "[Image #1] Like this", "pictures": [\#(picture)]}"#))
        #expect(one.0 == "Like this" && one.1.shown.map(\.id) == ["7-0-ab"] && one.1.hidden == 0)
        let gone = try #require(try told(#"{"kind": "user", "text": "[image]\n[Image #1] And this"}"#))
        #expect(gone.0 == "And this" && gone.1.shown.isEmpty && gone.1.hidden == 1)
        let quoted = try #require(try told(#"{"kind": "user", "text": "It says \"[image]\" there"}"#))
        #expect(quoted.0 == #"It says "[image]" there"# && quoted.1.isEmpty)
    }

    @Test func aPictureKeepsItsShape() {
        let most = CGSize(width: 280, height: 320)
        #expect(SayingPicture(id: "a", width: 1120, height: 560, type: "image/png").size(within: most) == CGSize(width: 280, height: 140))
        #expect(SayingPicture(id: "a", width: 100, height: 80, type: "image/png").size(within: most) == CGSize(width: 100, height: 80))
        #expect(SayingPicture(id: "a", width: 3000, height: 30, type: "image/png").size(within: most).height == 44)
    }

    @Test func whatGoesOnBehindEndsWithItsOwnEnd() throws {
        func uses(_ more: String) throws -> [Passage.Use] {
            let started = #"{"kind": "tool", "id": "a", "tool": "Bash", "text": "make", "is_behind": true}, {"kind": "ended", "id": "a", "ok": true}"#
            guard case .did(_, let uses)? = Passage.passages(of: try items("[\(started)\(more)]")).first else { return [] }
            return uses
        }
        #expect(try uses("").map(\.ok) == [nil], "that it began is not that it ended")
        #expect(try uses(#", {"kind": "finished", "id": "a", "ok": false}"#).map(\.ok) == [false])
    }

    @Test func theNameOfItsOwnerCountsMore() async throws {
        var talk = try #require(try await client.talks().sessions.first)
        (talk.subject, talk.label) = ("The cart", "")
        #expect(talk.name == "The cart")
        talk.subject = nil
        #expect(talk.name == talk.givenName)
    }

    @Test func aTitleLosesTheTagOfItsProgram() async throws {
        var talk = try #require(try await client.talks().sessions.first)
        (talk.title, talk.subject, talk.label) = ("<wake reason=\"timer\">Look again", nil, "")
        #expect(talk.name == "Look again")
    }

    @Test func wordsBecomePieces() {
        let pieces = ProsePiece.pieces(of: "# Head\nSome words\n- one\n  1. two\n```ts\nlet a = 1\n```\n| A | B |\n|---|---|\n| 1 | 2 |\n---")
        #expect(pieces.map(\.kind) == [.heading, .words, .point(mark: "•", depth: 0), .point(mark: "1.", depth: 1), .code(language: "ts"), .table(columns: 2), .line])
        #expect(pieces[0].source == "Head" && pieces[4].source == "let a = 1" && pieces[5].texts.count == 4)
        #expect(pieces[4].blocks[0].text.runs.contains { $0.foregroundColor != nil }, "code has colours")
    }

    @Test(arguments: [("It is **kept** here", "kept"), ("**注意：**请先保存", "注意："), ("他说**“可以”**了", "“可以”")])
    func whatIsStrongIsSo(text: String, strong: String) {
        let said = ProsePiece.inline(text)
        let found = said.runs.filter { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }.map { String(said.characters[$0.range]) }
        #expect(found == [strong] && !String(said.characters).contains("*") && !String(said.characters).unicodeScalars.contains("\u{E000}"))
    }

    @Test func onlyAddressesAndPathsLeadSomewhere() {
        func links(_ text: String) -> [String] { ProsePiece.inline(text).runs.compactMap { $0.link?.absoluteString } }
        #expect(links("See https://a.example/b and `src/a.ts:12`") == ["https://a.example/b", "path:src%2Fa%2Ets%3A12"])
        #expect(links("[x](file:///etc/hosts) [y](javascript:alert(1)) `a + b`").isEmpty)
    }

    /// Written letter by letter it becomes the same as at once, and what stands already is not made again.
    @Test func whatIsWrittenBecomesTheSame() {
        let text = "Words\n\n```swift\n" + (0..<90).map { "let a\($0) = \"\($0)\" /* b" + ($0.isMultiple(of: 2) ? "" : " */") }.joined(separator: "\n") + "\n```\nMore"
        var pieces: [ProsePiece] = []
        for count in stride(from: 7, through: text.count, by: 31) { pieces = ProsePiece.pieces(of: String(text.prefix(count)), like: pieces, isGrowing: true) }
        pieces = ProsePiece.pieces(of: text, like: pieces)
        #expect(pieces == ProsePiece.pieces(of: text))
        #expect(zip(pieces, ProsePiece.pieces(of: text)).allSatisfy { $0.blocks.map(\.text) == $1.blocks.map(\.text) })
    }

    @Test func aLongAnswerIsDrawnInParts() async throws {
        let text = (0..<60).map { "Paragraph \($0) " + String(repeating: "and some more words ", count: 12) }.joined(separator: "\n\n")
        let items = try items(#"[{"kind": "user", "text": "Why?"}, {"kind": "text", "text": "\#(text.replacingOccurrences(of: "\n", with: "\\n"))"}]"#)
        let made = await TalkPart.made(of: items, from: 0, like: .init())
        #expect(made.stretches.count > 8 && Set(made.stretches.map(\.id)).count == made.stretches.count)
        #expect(made.stretches.dropFirst().allSatisfy { $0.passage == made.passages[1].id })
    }

    /// Of a long session only the end is drawn, and what is drawn above it pushes nothing down.
    @Test @MainActor func onlyWhatIsNearIsDrawn() async throws {
        let sight = Sight(), parts = (0..<300).map { TalkPart(id: "\($0)", passage: "\($0)", content: .prose([]), gap: 20, guess: 80) }
        sight.put(parts)
        #expect(sight.drawn.upperBound == 300 && sight.drawn.count < 20 && sight.above == CGFloat(sight.drawn.lowerBound) * 100)
        let end = sight.above + CGFloat(sight.drawn.count) * 100, first = sight.drawn.lowerBound
        // They are taller than they were thought to be.
        func measure() { for part in sight.shown { sight.measure(part.id, 150) } }
        measure()
        sight.look(at: sight.above, 900)
        while sight.drawn.lowerBound == first { try await Task.sleep(for: .milliseconds(5)) }
        #expect(sight.end == end + CGFloat(300 - first) * 50, "the last one ends where it did")
        measure()
        #expect(!sight.leap(to: "3") && sight.drawn.contains(3) && sight.drawn.count < 40)
        #expect(sight.end == nil && sight.above == CGFloat(sight.drawn.lowerBound) * 100)
    }

    @Test @MainActor func wordsAreFoundFromTheLatest() async throws {
        let items = try items(#"[{"kind": "user", "text": "The cart"}, {"kind": "tool", "id": "a", "tool": "Bash", "text": "test cart"}, {"kind": "text", "text": "A **Cart**, and a cart."}]"#)
        let finding = Lookup()
        (finding.isOn, finding.words) = (true, "cart")
        await finding.look(in: await TalkPart.made(of: items, from: 0, like: .init()).stretches, isWhole: true)
        #expect(finding.hits.count == 4 && finding.place == 3)
        finding.go(up: true)
        #expect(finding.hit?.spot == Found.Spot(piece: 0, text: 0, time: 0))
        finding.go(up: false); finding.go(up: false)
        #expect(finding.place == 0, "round at the end")
    }
}

struct PlaceTests {
    @Test func aDeploymentSaysWhatIsIll() async throws {
        let places = try await client.told(.deployed) { if case .deployed(let it) = $0 { it } else { nil } }
        let ill = places.filter(\.isIll)
        #expect(ill.map(\.project) == ["harbour", "harbour"])
        #expect(ill.map(\.state) == [.failed, .live] && ill.last?.health == .down, "one did not get there, the other did and does not answer")
        let site = try #require(places.first { $0.project == "website" })
        #expect(site.label == "4f1c2ab" && site.place == "website.example" && site.title == "GitHub Pages")
        #expect(places.first { $0.machine == "workshop" }?.services.count == 3)
    }

    @Test(arguments: [("react", "react"), ("@types/node", "typescript"), ("langgraph-sdk", "langgraph"), ("grok", "grok"), ("codex", "openai"), ("gemini", "googlegemini")])
    func aPackageHasTheMarkOfItsMaker(name: String, picture: String) { #expect(Tech(name)?.mark == .picture(picture)) }

    @Test func aPackageNobodyKnowsHasNone() { #expect(Tech("left-pad") == nil) }
}

struct ToneTests {
    private func icon(_ parts: [(CGColor, CGRect)]) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 60, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for (colour, place) in parts { context.setFillColor(colour); context.fill(place) }
        return try #require(context.makeImage())
    }

    @Test func anIconIsRememberedByItsLargestColour() throws {
        let orange = CGColor(red: 1, green: 0.5, blue: 0, alpha: 1), blue = CGColor(red: 0, green: 0.2, blue: 1, alpha: 1)
        let tone = try #require(IconTone(try icon([(orange, CGRect(x: 0, y: 0, width: 60, height: 60)), (blue, CGRect(x: 0, y: 0, width: 60, height: 20))])))
        #expect(tone.red > 0.9 && tone.blue < 0.1)
    }

    @Test func oneInBlackAndWhiteHasNone() throws {
        let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1), black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        #expect(IconTone(try icon([(black, CGRect(x: 0, y: 0, width: 60, height: 60)), (white, CGRect(x: 10, y: 10, width: 30, height: 30))])) == nil)
    }
}

@MainActor
struct ArchiveTests {
    @Test func knowsWhatWasPutAway() async throws {
        let talks = try await Client.made.talks()
        #expect(talks.sessions.filter { $0.isArchived == true }.map(\.title) == ["Try the new queue"])
    }
}
