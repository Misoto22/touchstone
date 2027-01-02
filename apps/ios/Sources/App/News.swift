import Foundation

/// Something worth a notification, in words.
struct News: Hashable, Identifiable {
    /// What the owner can choose to be told of.
    enum Kind: String, CaseIterable { case sessions, waiting, failing, holes, finished }

    var id: String
    var kind: Kind
    var project: String
    var words: String

    init(_ event: Event) {
        (id, project) = (event.facts.sorted().joined(separator: "\n"), event.project)
        switch event.about {
        case .finished(let title, let outcome):
            let what = String(localized: outcome.title)
            (kind, words) = (.finished, title.isEmpty ? what : "\(title) · \(what)")
        case .matter(let matter):
            (kind, words) = (matter.newsKind, matter.sentence)
        }
    }
}

extension Matter {
    fileprivate var newsKind: News.Kind {
        switch kind {
        case .decide, .ready, .stuck: .waiting
        case .failing: .failing
        case .holes: .holes
        }
    }
}
