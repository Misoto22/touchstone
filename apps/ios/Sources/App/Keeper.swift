import Foundation
import WidgetKit

/// What stays on this device: the last answers, which the core keeps in a folder of their own, and what the widget shows.
struct Keeper: Sendable {
    /// Nil is the folder shared with the widget.
    var folder: URL?
    private static let glance = "glance.json"

    /// They can be read anew at any time, so they have no place in a backup.
    var answers: URL { SharedFolder.inner("answers", in: folder) }

    /// Only this device knows them. They are nobody's business but its owner's, so they are in no backup either.
    var drafts: URL { SharedFolder.inner("drafts", in: folder) }

    func keep(_ glance: Glance) {
        SharedFolder.write(try? JSONEncoder().encode(glance), Self.glance, in: folder)
        WidgetCenter.shared.reloadAllTimelines()
    }

    func forget() {
        SharedFolder.write(nil, Self.glance, in: folder)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

extension Glance {
    private static let most = 4

    init(_ outlook: Outlook, of projects: [Project], at: Date) {
        let known = projects.flatMap(\.repositories).filter(\.isKnown)
        self.init(
            at: known.filter { !$0.unread.isEmpty || !$0.actions.problem.isEmpty }.compactMap(\.read).min() ?? at, needing: outlook.needing.count,
            working: outlook.working, unknown: outlook.unknown,
            items: outlook.needing.prefix(Self.most).compactMap { name in
                outlook.matters.first { $0.project == name }.map { Item(project: name, words: $0.sentence, isCalm: $0.isCalm) }
            })
    }
}
