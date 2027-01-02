import CoreGraphics
import Foundation

/// A part of a session that is drawn by itself: what was asked, what was done, or no more of an answer than is made in a moment.
struct TalkPart: Identifiable, Equatable, Sendable {
    enum Content: Equatable, Sendable {
        case passage(Passage)
        case prose([ProsePiece])
    }

    var id: String
    /// Of the passage that it belongs to.
    var passage: String
    var content: Content
    /// What is between it and the one before.
    var gap: CGFloat
    /// How tall it will be, more or less, until somebody has seen it.
    var guess: CGFloat

    /// What was made of a session, so that only what is new in it has to be made the next time.
    struct Made: Sendable {
        var passages: [Passage] = []
        var stretches: [TalkPart] = []
        fileprivate var answers: [String: (text: String, stretches: [TalkPart])] = [:]
    }

    @concurrent static func made(of items: [SayingItem], from first: Int, like known: Made) async -> Made {
        var made = Made(passages: Passage.passages(of: items, from: first))
        for passage in made.passages {
            if case .said(let id, let text) = passage {
                let all = known.answers[id].flatMap { $0.text == text ? $0.stretches : nil } ?? parts(of: text, id)
                made.answers[id] = (text, all)
                made.stretches += all
            } else { made.stretches.append(TalkPart(id: passage.id, passage: passage.id, content: .passage(passage), gap: between, guess: passage.guess)) }
        }
        return made
    }

    /// Between two passages, and how many letters are drawn at once.
    private static let between: CGFloat = 20, most = 900

    private static func parts(of text: String, _ id: String) -> [TalkPart] {
        var all: [TalkPart] = [], part: [ProsePiece] = [], letters = 0, last: ProsePiece?
        func close() {
            guard let first = part.first else { return }
            all.append(TalkPart(id: all.isEmpty ? id : "\(id)/\(all.count)", passage: id, content: .prose(part), gap: last.map { Prose.room(between: $0, and: first) } ?? between, guess: part.reduce(0) { $0 + $1.guess }))
            (last, part, letters) = (part.last, [], 0)
        }
        for piece in ProsePiece.pieces(of: text) {
            let count = piece.source.utf8.count
            if letters > 0, letters + count > most || part.count > 11 { close() }
            part.append(piece)
            letters += count
        }
        close()
        return all
    }
}

extension ProsePiece {
    fileprivate var guess: CGFloat {
        switch kind {
        case .code: 34 + CGFloat(blocks.reduce(0) { $0 + $1.lines }) * 18 + 28
        case .table(let columns): CGFloat(texts.count / max(columns, 1)) * 32 + 40
        case .line: 17
        case .words, .heading, .point: lines(of: source) * 23 + 10
        }
    }
}

extension Passage {
    fileprivate var guess: CGFloat {
        switch self {
        case .asked(_, let text, _, let files, let images): min(lines(of: text), 9) * 23 + 20 + CGFloat(files.count) * 60 + (images.isEmpty ? 0 : 220)
        case .said(_, let text): lines(of: text) * 23
        case .did: 36
        case .mail: 130
        case .note: 18
        }
    }
}

/// As many as it may take on a page, where a letter of three bytes is as wide as two others.
private func lines(of text: String) -> CGFloat { CGFloat(text.utf8.count / 90 + text.utf8.count { $0 == 10 } + 1) }
