import SwiftUI

/// Which sessions a list shows, in which order, and under which titles.
struct TalkOrder: Hashable {
    enum Group: String, CaseIterable { case status, project, category, side, machine, provider, none }
    enum Sort: String, CaseIterable { case latest, name, oldest }
    enum Status: String, CaseIterable { case asking, working, unread, pull }

    var group = Group.status
    var sort = Sort.latest
    var project = ProjectChoice.all
    /// Nil each: all of them.
    var kind: String?
    var side: Duty?
    var machine: String?
    var provider: String?
    var status: Status?

    var isFiltered: Bool { self != unfiltered }
    /// The same order and titles, with everything in it.
    var unfiltered: Self { .init(group: group, sort: sort) }

    @MainActor
    func takes(_ talk: Talk, in app: AppModel) -> Bool {
        guard kind == nil || talk.kind == kind, machine == nil || talk.machine == machine, provider == nil || talk.provider == provider else { return false }
        guard side == nil || app.duty(of: talk) == side, project == .all || project.takes(app.home(of: talk.project)?.name) else { return false }
        return switch status {
        case nil: true
        case .asking: talk.asks
        case .working: talk.isBusy
        case .unread: app.seenTalks.isNew(talk)
        case .pull: talk.pull != nil
        }
    }

    /// What is pinned stays on top, whatever the order.
    func sorted(_ talks: [Talk]) -> [Talk] {
        talks.sorted {
            if ($0.isPinned == true) != ($1.isPinned == true) { return $0.isPinned == true }
            return switch sort {
            case .latest: $0.updated > $1.updated
            case .oldest: $0.updated < $1.updated
            case .name: $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
    }
}

/// Kept as lines of `what=which`, of which only those that are not as usual are written.
extension TalkOrder: RawRepresentable {
    init?(rawValue: String) {
        self.init()
        for line in rawValue.split(separator: "\n") {
            guard let mark = line.firstIndex(of: "=") else { continue }
            let value = String(line[line.index(after: mark)...])
            switch line[..<mark] {
            case "group": group = Group(rawValue: value) ?? .status
            case "sort": sort = Sort(rawValue: value) ?? .latest
            case "project": project = .one(value)
            case "others": project = .others
            case "kind": kind = value
            case "side": side = Duty(rawValue: value)
            case "machine": machine = value
            case "provider": provider = value
            case "status": status = Status(rawValue: value)
            default: break
            }
        }
    }

    var rawValue: String {
        let project: (String, String?) = self.project == .others ? ("others", "1") : ("project", self.project.project)
        let all = [("group", group.rawValue), ("sort", sort.rawValue), project, ("kind", kind), ("side", side?.rawValue), ("machine", machine), ("provider", provider), ("status", status?.rawValue)]
        return all.compactMap { name, value in value.map { "\(name)=\($0)" } }.joined(separator: "\n")
    }
}

/// Sessions that stand under one title.
struct TalkSection: Identifiable {
    var id: String
    var title: LocalizedStringResource
    /// How many are shown before the way to all of them.
    var most = 5
    var talks: [Talk]
}

extension TalkOrder {
    @MainActor
    func sections(of talks: [Talk], in app: AppModel, at: Date) -> [TalkSection] {
        let talks = sorted(talks)
        switch group {
        case .status: return Self.byStatus(talks, at: at)
        case .none: return talks.isEmpty ? [] : [.init(id: "all", title: "Sessions", most: 12, talks: talks)]
        case .project: return gathered(talks, last: "Other folders") { app.home(of: $0.project)?.name }
        case .category: return gathered(talks, last: "No category", order: app.conventions.value?.common.kinds.map(\.name) ?? []) { $0.kind }
        case .side: return gathered(talks, last: "No category", order: Duty.allCases.map { String(localized: $0.title) }) { app.duty(of: $0).map { String(localized: $0.title) } }
        case .machine: return gathered(talks, last: "Other") { talk in app.control.value?.machines.first { $0.id == talk.machine }?.name ?? talk.machine }
        case .provider: return gathered(talks, last: "Other") { talk in app.providers.value?.first { $0.id == talk.provider }?.name ?? talk.provider.capitalized }
        }
    }

    /// By a name of each, in the order given, and otherwise as the first of each comes.
    private func gathered(_ talks: [Talk], last: LocalizedStringResource, order: [String] = [], by name: (Talk) -> String?) -> [TalkSection] {
        var names = order, all: [String: [Talk]] = [:], rest: [Talk] = []
        for talk in talks {
            guard let name = name(talk) else { rest.append(talk); continue }
            if !names.contains(name) { names.append(name) }
            all[name, default: []].append(talk)
        }
        return names.compactMap { name in all[name].map { .init(id: name, title: "\(name)", most: 4, talks: $0) } } + (rest.isEmpty ? [] : [.init(id: "-", title: last, most: 4, talks: rest)])
    }

    /// In the order in which one looks for them: what waits, what is at work, and what was before by its day.
    private static func byStatus(_ talks: [Talk], at: Date) -> [TalkSection] {
        let calendar = Calendar.current, yesterday = at.addingTimeInterval(-86400)
        var asking: [Talk] = [], pinned: [Talk] = [], busy: [Talk] = [], today: [Talk] = [], before: [Talk] = [], earlier: [Talk] = []
        for talk in talks {
            if talk.asks { asking.append(talk) } else if talk.isPinned == true { pinned.append(talk) } else if talk.isBusy { busy.append(talk) } else if calendar.isDate(talk.at, inSameDayAs: at) {
                today.append(talk)
            } else if calendar.isDate(talk.at, inSameDayAs: yesterday) { before.append(talk) } else { earlier.append(talk) }
        }
        let all: [TalkSection] = [
            .init(id: "asking", title: "Needs you", talks: asking), .init(id: "pinned", title: "Pinned", talks: pinned), .init(id: "busy", title: "Working", most: 4, talks: busy),
            .init(id: "today", title: "Today", most: 4, talks: today), .init(id: "yesterday", title: "Yesterday", most: 3, talks: before), .init(id: "earlier", title: "Earlier", most: today.isEmpty && before.isEmpty ? 6 : 2, talks: earlier),
        ]
        return all.filter { !$0.talks.isEmpty }
    }
}
