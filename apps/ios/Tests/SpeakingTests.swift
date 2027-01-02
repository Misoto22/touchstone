import Foundation
import Testing
import UIKit

@testable import Touchstone

/// What goes to an agent along with words, and words that were said.
@MainActor
struct SpeakingTests {
    private let client = Client.made

    @Test func whatWasSaidIsThereAfterThePause() async {
        Dictation.script = ["The cart", "The cart hangs."]
        let dictation = Dictation()
        await dictation.begin(client)
        #expect(dictation.state == .listening)
        try? await Task.sleep(for: .seconds(1.2))
        #expect(!dictation.levels.isEmpty)
        #expect(await dictation.finish() == "The cart hangs.")
        #expect(dictation.state == .off)
    }

    @Test func nothingIsLeftOfWhatWasDiscarded() async {
        Dictation.script = ["The cart"]
        let dictation = Dictation()
        await dictation.begin(client)
        try? await Task.sleep(for: .milliseconds(200))
        dictation.cancel()
        #expect(dictation.words.isEmpty && dictation.state == .off)
    }

    @Test func aPictureIsMadeSmallerAndIsThere() async {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 1500), format: format).image { $0.fill(CGRect(x: 0, y: 0, width: 3000, height: 1500)) }
        let attachments = Attachments()
        await attachments.add(photo: picture.pngData() ?? Data(), client)
        #expect(attachments.given == ["made-up"] && !attachments.isGoing && attachments.problem == nil)
        #expect(attachments.items.first?.picture != nil)
    }

    @Test func whatIsTooLargeStaysHere() async throws {
        let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).log")
        try Data(count: 12_000_001).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let attachments = Attachments()
        await attachments.add(file, client)
        #expect(attachments.items.isEmpty && attachments.problem != nil)
    }

    @Test func filesAndTheLengthBeforeAreKnown() throws {
        let items = try items(#"[{"kind": "note", "text": "compacted", "tokens": 148000}, {"kind": "user", "text": "", "files": ["notes.md"]}]"#)
        let passages = Passage.passages(of: items)
        guard passages.count == 2, case .note(_, _, 148_000) = passages[0], case .asked(_, "", _, ["notes.md"], _) = passages[1] else { Issue.record("\(passages)"); return }
    }

    @Test func aKindOfNewsCanBeSilenced() throws {
        let notices = Notices(store: try #require(UserDefaults(suiteName: UUID().uuidString)))
        #expect(News.Kind.allCases.allSatisfy(notices.tells))
        notices.tell(.holes, false)
        #expect(!notices.tells(.holes) && notices.tells(.failing))
        notices.tell(.holes, true)
        #expect(notices.tells(.holes))
    }
}
