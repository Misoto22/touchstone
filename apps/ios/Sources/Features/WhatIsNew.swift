import MisotoComponents
import MisotoTheme
import SwiftUI

/// What is new: the changes that wait for a version, and the versions with what came in each.
struct WhatIsNew: View {
    var project: Project
    var most = 2
    var at: Date

    private struct Entry<Value>: Identifiable {
        var id: URL
        var place: Repository
        var value: Value
    }

    var body: some View {
        let places = project.repositories
        let news = places.flatMap { place in (place.development?.news ?? []).map { Entry(id: $0.url, place: place, value: $0) } }
            .sorted { $0.value.at > $1.value.at }
        let releases = places.flatMap { place in (place.development?.releases ?? []).map { Entry(id: $0.url, place: place, value: $0) } }
            .sorted { $0.value.published > $1.value.published }
        ShortSection(releases.isEmpty ? "Latest changes" : "Not released yet", items: news, most: most + 1, inset: Headline.Mark.inset) { each in
            Link(destination: each.id) { change(each.value, each.place) }.buttonStyle(Pressable())
        }
        ShortSection("What is new", items: releases, most: most, inset: 0) { each in
            Link(destination: each.id) { ReleaseRow(release: each.value, place: places.count > 1 ? each.place.name : nil, at: at) }.buttonStyle(Pressable())
        }
    }

    private func change(_ commit: DevelopmentCommit, _ place: Repository) -> some View {
        let headline = Headline(commit.title)
        return Row(title: Text(verbatim: headline.words), lines: 2, minHeight: 0) {
            Headline.Mark(kind: headline.kind)
        } detail: {
            let when = Text("\(Text(headline.kind.title)) · \(ago(commit.at, at: at))")
            (project.repositories.count > 1 ? Text("\(place.name) · \(when)") : when).oneLine()
        } end: {
        } under: {
        }
    }
}

private struct ReleaseRow: View {
    var release: DevelopmentRelease
    var place: String?
    var at: Date
    private static let most = 3
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: release.version).font(.app(.callout, .semibold)).foregroundStyle(theme.ink)
                if let place { Text(verbatim: place).font(.app(.footnote)).foregroundStyle(theme.secondaryInk).lineLimit(1) }
                Spacer(minLength: 8)
                When(date: release.published, at: at)
            }
            ForEach(release.notes.prefix(Self.most), id: \.self) { note in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(theme.colors.tertiaryInk).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
                    Text(verbatim: note.prefix(1).uppercased() + note.dropFirst()).lineLimit(3).multilineTextAlignment(.leading)
                }
                .font(.app(.subheadline)).foregroundStyle(theme.secondaryInk)
            }
            if release.notes.count > Self.most {
                Text("and \(release.notes.count - Self.most) more").font(.app(.footnote)).foregroundStyle(theme.colors.tertiaryInk).padding(.leading, 12)
            }
        }
        .padding(Space.margin)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

extension HeadlineKind {
    var title: LocalizedStringResource {
        switch self {
        case .feature: "New"
        case .fix: "Fixed"
        case .speed: "Faster"
        case .docs: "Words"
        case .upkeep: "Upkeep"
        case .other: "Change"
        }
    }

    var symbol: String {
        switch self {
        case .feature: "plus"
        case .fix: "wrench.adjustable"
        case .speed: "hare"
        case .docs: "text.alignleft"
        case .upkeep: "gearshape"
        case .other: "circle.fill"
        }
    }
}

extension Headline {
    /// What kind of change it is, in the space of a word.
    struct Mark: View {
        var kind: HeadlineKind
        static let inset: CGFloat = 40

        var body: some View { WorkIcon(symbol: kind.symbol, tint: Hue.gray.tint, size: Ground.sign) }
    }
}
