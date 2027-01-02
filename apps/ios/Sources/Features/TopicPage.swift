import MisotoComponents
import MisotoTheme
import SwiftUI

/// The four questions about one project, or about all of them, beside each other.
struct TopicPage: View {
    @State var topic: Topic
    /// Nil: all of them.
    var project: String?
    @Environment(AppModel.self) private var app

    var body: some View {
        SidePages(selection: $topic, choices: Topic.allCases.map { .init(value: $0, name: $0.title, symbol: $0.symbol) }, refresh: app.readProjects) { topic in
            LoadedContent(loaded: app.projects) { all, at in
                let chosen = project.flatMap { app.project($0) }
                if project != nil, chosen == nil { Gone() } else {
                    let places = (chosen.map { [$0] } ?? all).flatMap(\.repositories)
                    switch topic {
                    case .checks: if let chosen { Checks(project: chosen, at: at) } else { ChecksTopic(places: places, at: at) }
                    case .security:
                        if let chosen { Holes(project: chosen) } else { HolesTopic(places: places) }
                        Unguarded(places: places)
                    case .packages: PackagesTopic(places: places, isWhole: chosen == nil, at: at)
                    case .releases: if let chosen { TopicReleases(project: chosen, at: at) } else { VersionsTopic(places: places, at: at) }
                    }
                }
            }
        }
        .named(Text(topic.title))
        .follows(.projects)
    }
}

extension Topic {
    var title: LocalizedStringResource {
        switch self {
        case .checks: "CI"
        case .security: "Security"
        case .packages: "Packages"
        case .releases: "Releases"
        }
    }

    var symbol: String {
        switch self {
        case .checks: "checklist"
        case .security: "lock.shield"
        case .packages: "shippingbox"
        case .releases: "tag"
        }
    }
}

/// Packages of one project with a known hole. Where an update closes one, it can be merged from here.
private struct Holes: View {
    var project: Project

    private struct Entry: Identifiable {
        var place: Repository
        var hole: Hole
        var id: String { "\(place.id) \(hole.id)" }
    }

    var body: some View {
        let all = project.repositories.flatMap { place in place.holes.map { Entry(place: place, hole: $0) } }
        if all.isEmpty { Nothing(words: "No known holes", unknown: project.repositories.count { !$0.isKnown }) } else {
            section("Serious", all.filter(\.hole.isPressing))
            section("Less serious", all.filter { !$0.hole.isPressing })
        }
    }

    private func section(_ title: LocalizedStringResource, _ items: [Entry]) -> some View {
        ShortSection(title, items: items, most: 5, texts: { [$0.hole.package] }) { each in
            HStack(spacing: 0) {
                Link(destination: each.hole.url) { row(each) }.buttonStyle(Pressable())
                if let remedy = each.place.remedy(for: each.hole), each.place.canUpgrade {
                    UpgradeButton(change: remedy, place: each.place).padding(.trailing, Space.margin)
                }
            }
        }
    }

    private func row(_ each: Entry) -> some View {
        let hole = each.hole
        return Row(title: Text(verbatim: hole.package)) {
            TechIcon(name: hole.package, source: hole.ecosystem, symbol: "shippingbox")
        } detail: {
            (hole.fixed.isEmpty ? Text("no version without it yet") : Text("closed by \(hole.fixed)")).of(each.place, in: project).oneLine()
            Sign(Text(hole.severity.title), "exclamationmark.shield.fill", hole.severity.hue).font(.app(.footnote))
        } end: {
        } under: {
        }
    }
}

/// Merges one update once its checks pass.
struct UpgradeButton: View {
    var change: Change
    var place: Repository
    @Environment(AppModel.self) private var app

    var body: some View {
        if place.isAsked(change) {
            Sign(Text("Queued"), "clock", .blue).font(.app(.footnote))
        } else {
            Act("Upgrade", symbol: "arrow.up") { try await app.setTask(String(change.number), agent: Run.upgrade, in: place.repository) }
                .labelStyle(.titleOnly).font(.app(.footnote, .semibold)).buttonStyle(.quiet).buttonBorderShape(.capsule).controlSize(.small)
        }
    }
}

/// The versions of one project, with what came in each and what waits for the next.
struct TopicReleases: View {
    var project: Project
    var at: Date

    var body: some View {
        if project.release == nil { Nothing(words: "No releases yet", unknown: project.repositories.count { !$0.isKnown }) }
        WhatIsNew(project: project, most: 3, at: at)
    }
}

extension Text {
    /// Names the repository where the project has several.
    func of(_ place: Repository, in project: Project) -> Text { project.repositories.count > 1 ? Text("\(place.name) · \(self)") : self }
}
