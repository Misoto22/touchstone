import MisotoMotion
import SwiftUI

/// Something that is asked beside a session, and answered by a copy of it. The session itself hears nothing of it.
@MainActor @Observable
final class Aside {
    /// Another question, or the last one once more to another model.
    enum Kind { case question, second }

    let of: TalkKey
    let kind: Kind
    /// What was asked first. The copy has all that was said before it too, which is not shown again.
    private(set) var question = ""
    /// Who answers. Nil: who works in the session.
    private(set) var choice: Choice?
    /// Reads the copy, as soon as there is one.
    private(set) var reader: SessionReader?
    private(set) var isAsking = false
    /// Where the question stands in the copy.
    private var place: String?

    init(of key: TalkKey, kind: Kind) { (of, self.kind) = (key, kind) }

    /// What came after the question.
    var passages: ArraySlice<Passage> {
        guard let place, let reader, case let hidden = reader.hiddenAnswer, case let all = reader.passages.prefix(while: { $0.id != hidden }), let at = all.firstIndex(where: { $0.id == place }) else { return [] }
        return all[(at + 1)...]
    }

    var isWorking: Bool { isAsking || reader.map { $0.isRunning || $0.sent != nil || !$0.hasRead } == true }
    var hasAnswer: Bool { reader?.flowing.isOn == true || passages.contains { if case .said = $0 { true } else { false } } }

    /// Gives why it was not asked, or nothing.
    func ask(_ words: String, as talk: Talk?, _ client: Client?) async -> String? {
        guard let client, !isAsking else { return nil }
        if let reader {
            let problem = await whyRefused { try await client.perform(.say(to: reader.key, opening: Opening(text: words, mode: .plan, name: talk?.model ?? "", effort: talk?.effort ?? "", aside: true))) }
            if problem == nil { withAnimation(Moves.choice) { reader.sent = .init(text: words, files: []) } }
            return problem
        }
        return await begin(words, Opening(text: words, mode: .plan, name: talk?.model ?? "", effort: talk?.effort ?? "", copied: true, aside: true), by: of.provider, client)
    }

    /// Lets another model answer what was asked last, without what was answered already.
    func ask(_ choice: Choice, again question: String, _ client: Client?) async -> String? {
        guard let client, !isAsking, reader == nil else { return nil }
        withAnimation(Moves.room) { self.choice = choice }
        let problem = await begin(question, Opening(text: "", mode: .plan, name: choice.name, effort: choice.effort, provider: choice.provider, copied: true, aside: true, again: true), by: choice.provider, client)
        if problem != nil { withAnimation(Moves.room) { self.choice = nil } }
        return problem
    }

    private func begin(_ words: String, _ opening: Opening, by provider: String, _ client: Client) async -> String? {
        withAnimation(Moves.choice) { (question, isAsking) = (words, true) }
        defer { withAnimation(Moves.choice) { isAsking = false } }
        var made: Done?
        let problem = await whyRefused { made = try await client.perform(.say(to: of, opening: opening)) }
        guard problem == nil, let id = made?.id else {
            question = ""
            return problem
        }
        reader = SessionReader(key: TalkKey(machine: of.machine, provider: provider, id: id))
        return nil
    }

    /// The latest that says the same is the one: what is asked after it is not there yet when this first looks.
    func find() {
        guard place == nil, let reader else { return }
        let found = reader.passages.last { if case .asked(_, let text, _, _, _) = $0 { text.contains(question) } else { false } }
        withAnimation(Moves.news) { place = found?.id }
    }

    /// Makes it a session like any other, called after what was asked.
    func keep(_ client: Client) async -> String? {
        guard let reader else { return nil }
        return await whyRefused {
            try await client.perform(.archive(talk: reader.key, away: false))
            try await client.perform(.label(talk: reader.key, name: String(question.split(separator: "\n").first?.prefix(80) ?? ""), isPinned: false, category: ""))
        }
    }

    /// It is in no list as long as nobody keeps it, so there is only its work to end.
    func drop(_ client: Client?) {
        guard let client, let reader, reader.isRunning else { return }
        Task { try? await client.perform(.halt(talk: reader.key)) }
    }
}

extension AppModel {
    func ask(beside key: TalkKey, _ kind: Aside.Kind) { withAnimation(Moves.room) { aside = Aside(of: key, kind: kind) } }

    func dropAside() {
        aside?.drop(client)
        withAnimation(Moves.room) { aside = nil }
    }

    /// Gives why not, or nothing.
    func keepAside() async -> String? {
        guard let client, let aside, let key = aside.reader?.key else { return nil }
        if let problem = await aside.keep(client) { return problem }
        await readTalks()
        withAnimation(Moves.room) { self.aside = nil }
        paths[tab, default: []].append(.session(key))
        return nil
    }
}

extension SessionReader {
    /// Nil where nothing was asked yet.
    var lastQuestion: String? { passages.lazy.reversed().compactMap { if case .asked(_, let text, _, _, _) = $0 { text } else { nil } }.first }
    /// What came after it.
    var lastAnswer: ArraySlice<Passage> {
        guard let at = passages.lastIndex(where: { if case .asked = $0 { true } else { false } }) else { return [] }
        return passages[(at + 1)...]
    }
}
