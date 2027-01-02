import MisotoCharts
import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// The three ways to be found: in search results, in answers above them, and by the models themselves.
enum Aim: CaseIterable, Hashable {
    case seo, aeo, geo

    var name: String { switch self { case .seo: "SEO"; case .aeo: "AEO"; case .geo: "GEO" } }
    var purpose: LocalizedStringResource {
        switch self { case .seo: "Found in search results"; case .aeo: "Used in Google's AI answers"; case .geo: "Read by ChatGPT, Claude and Perplexity" }
    }
    var symbol: String { switch self { case .seo: "magnifyingglass"; case .aeo: "text.bubble"; case .geo: "sparkles" } }
    var points: [WebsitePoint] {
        switch self { case .seo: [.shown, .sitemap, .description]; case .aeo: [.structured]; case .geo: [.llms] }
    }

    func readers(_ readable: WebsiteReadable) -> [WebsiteReadableReader] {
        let searches = ["Google", "Bing"]
        return readable.readers.filter { switch self { case .seo: searches.contains($0.name); case .aeo: $0.name == "Google"; case .geo: !searches.contains($0.name) } }
    }

    /// Red where somebody is kept out, amber where something is missing.
    func hue(_ readable: WebsiteReadable) -> Hue {
        readable.isHidden || readers(readable).contains { !$0.may } ? .red : points.allSatisfy(readable.has) ? .green : .amber
    }
}

/// How a website does in each of the three, in one line.
private struct AimMarks: View {
    var readable: WebsiteReadable

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Aim.allCases, id: \.self) { aim in
                let hue = aim.hue(readable)
                HStack(spacing: 4) {
                    Image(systemName: hue == .green ? "checkmark" : hue == .red ? "xmark" : "exclamationmark").font(.app(.caption2, .semibold))
                    Text(verbatim: aim.name).font(.app(.caption, .semibold))
                }
                .foregroundStyle(hue.words).padding(.horizontal, 7).padding(.vertical, 3).background(hue.tint.soft, in: .capsule)
                .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: aim.name)).accessibilityValue(hue == .green ? Text("In place") : hue == .red ? Text("Somebody may not read it") : Text("Something is missing"))
            }
        }
    }
}

extension WebsitePoint {
    var name: LocalizedStringResource {
        switch self { case .shown: "May be found"; case .sitemap: "Sitemap"; case .description: "Description"; case .structured: "Structured data"; case .llms: "llms.txt" }
    }
    var purpose: LocalizedStringResource {
        switch self {
        case .shown: "Its first page does not ask to be left out"
        case .sitemap: "Tells search engines which pages there are"
        case .description: "The words under its name in the results"
        case .structured: "Says to machines what it is about"
        case .llms: "A short guide for AI models"
        }
    }
    var symbol: String { switch self { case .shown: "eye"; case .sitemap: "map"; case .description: "text.quote"; case .structured: "curlybraces"; case .llms: "sparkles" } }
}

/// A website in a list: how often it was found, or else whether it can be.
struct WebsiteRow: View {
    var site: Website
    var namesProject = false

    var body: some View {
        NavigationLink(value: Place.website(site.host)) {
            Row(title: Text(verbatim: site.host), way: .on) { if namesProject, !site.project.isEmpty { TalkTile(name: site.project) } else { WorkIcon(symbol: "magnifyingglass", tint: Hue.blue.tint, size: Space.icon) } } detail: {
                if let seen = site.found?.results {
                    Text("\(short(seen.now.clicks)) clicks, seen \(short(seen.now.impressions)) times").oneLine()
                } else if site.readable == nil { Awaited(site.problem.isEmpty ? nil : Text("It did not answer"), width: 120) }
            } end: { if let seen = site.found?.results { Against(now: seen.now.clicks, before: seen.before.clicks) } } under: { if let readable = site.readable { AimMarks(readable: readable) } }
        }
        .buttonStyle(Pressable())
    }
}

/// Against the four weeks before.
private struct Against: View {
    var now: Int
    var before: Int

    var body: some View {
        if before > 0, now != before {
            let share = Double(now - before) / Double(before)
            HStack(spacing: 3) {
                Image(systemName: share > 0 ? "arrow.up.right" : "arrow.down.right").imageScale(.small)
                Text(abs(share), format: .percent.precision(.fractionLength(0)))
            }
            .font(.app(.footnote, .semibold).monospacedDigit()).foregroundStyle((share > 0 ? Hue.green : .amber).words)
            .accessibilityElement(children: .ignore).accessibilityLabel(share > 0 ? Text("Up \(share, format: .percent.precision(.fractionLength(0)))") : Text("Down \(-share, format: .percent.precision(.fractionLength(0)))"))
        }
    }
}

/// Every website, those first that somebody may not read.
struct WebsitesPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Page(refresh: app.readWebsites) {
            LoadedContent(loaded: app.websites) { websites, _ in
                if websites.sites.isEmpty { EmptyScene("No websites", systemImage: "globe", description: Text("The homepage of a repository on GitHub shows up here.")) }
                let shut = websites.sites.filter { $0.readable?.isShut == true }, open = websites.sites.filter { $0.readable?.isShut != true }
                ShortSection("Needs a look", items: shut, most: 3) { WebsiteRow(site: $0, namesProject: true) }
                ShortSection("With figures from Google", items: open.filter { $0.found != nil }.sorted { ($0.found?.results.now.clicks ?? 0) > ($1.found?.results.now.clicks ?? 0) }, most: 5, texts: { [$0.host, $0.project] }) {
                    WebsiteRow(site: $0, namesProject: true)
                }
                ShortSection("Without figures", items: open.filter { $0.found == nil }, most: 5, texts: { [$0.host, $0.project] }) { WebsiteRow(site: $0, namesProject: true) }
                if websites.access != .ready { NoFigures(access: websites.access) }
            }
        }
        .named("SEO, AEO, GEO")
        .follows(.websites, .projects)
    }
}

/// Why there are no figures, and what to do about it.
private struct NoFigures: View {
    var access: WebsitesAccess

    var body: some View {
        switch access {
        case .refused: ToConnect(tech: "google", symbol: "key", title: "Google refused the account", words: "Look whether the service account in `search_account` still exists.")
        case .ready: ToConnect(tech: "google", symbol: "person.badge.plus", title: "See its clicks", words: "Add Touchstone's Google account as a user of this website in Search Console.", to: URL(string: "https://search.google.com/search-console/users"))
        default: ToConnect(tech: "google", symbol: "link", title: "See clicks and AI answers", words: "Connect Google Search Console on your computer: put a service account in `search_account` of `machines.toml`.")
        }
    }
}

/// One website: how it is found in Google and its AI answers, where that is known, and what readers of all kinds can do with it.
struct WebsitePage: View {
    var host: String
    @Environment(AppModel.self) private var app
    @State private var aim = Aim.seo

    private var site: Website? { app.websites.value?.sites.first { $0.host == host } }

    var body: some View {
        SidePages(selection: $aim, choices: Aim.allCases.map { .init(value: $0, name: "\($0.name)", symbol: $0.symbol) }, refresh: app.readWebsites) { aim in
            LoadedContent(loaded: app.websites) { websites, _ in
                if let site {
                    AimHead(site: site, aim: aim)
                    if aim != .geo, let found = site.found { FoundSide(found: found, isInAnswers: aim == .aeo) }
                    ReadableSide(site: site, aim: aim)
                    if aim != .geo, site.found == nil, websites.access != .ready || site.property.isEmpty { NoFigures(access: websites.access) }
                    if aim == .geo { Text("ChatGPT, Claude and Perplexity tell nobody how often they name a website.").font(.app(.footnote)).foregroundStyle(Hue.gray.words).fixedSize(horizontal: false, vertical: true) }
                } else { EmptyScene("This website is no longer shown", systemImage: "globe") }
            }
        }
        .named(Text(verbatim: host))
        .toolbar { BarItem { BelongsMenu(kind: .site, id: host, project: site?.project ?? "", read: app.readWebsites) } }
        .follows(.websites, .projects)
    }
}

private struct FoundSide: View {
    private enum Measure: Hashable { case clicks, impressions }

    var found: WebsiteFound
    /// What Google's AI answers showed, and not the links.
    var isInAnswers: Bool
    @State private var measure = Measure.clicks
    @Namespace private var space
    @Environment(\.misotoTheme) private var theme

    private var seen: WebsiteSeen { isInAnswers ? found.answers : found.results }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: Space.gap) {
                figure("Clicks", .clicks, seen.now.clicks, seen.before.clicks)
                figure("Times seen", .impressions, seen.now.impressions, seen.before.impressions)
            }
            MisotoLineChart(
                categories: seen.days.map { day($0.day) },
                series: [ChartSeries(String(localized: measure == .clicks ? "Clicks" : "Times seen"), values: seen.days.map { Double(measure == .clicks ? $0.clicks : $0.impressions) }, color: Series.colours[measure == .clicks ? 2 : 1])],
                area: .gradient, format: ChartValueFormat { short(Int($0)) }, height: 160, title: String(localized: "Found by day")
            )
            .chartIdentity("\(isInAnswers) \(measure)")
            if let position = seen.now.position, position > 0 { Text("On average in place \(position, format: .number.precision(.fractionLength(1)))").font(.app(.footnote)).foregroundStyle(theme.secondaryInk) }
        }
        .padding(Space.margin).card()
        if isInAnswers { Text("AI Overviews and AI Mode together.").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true) }
        ShortSection("Searched for", items: seen.searches, most: 3) { top($0, Text(verbatim: $0.name), "magnifyingglass") }
        ShortSection("Pages", items: seen.pages, most: 2) { top($0, Text(verbatim: URL(string: $0.name).map { $0.path().isEmpty ? "/" : $0.path() } ?? $0.name), "doc.text") }
        // One that is read without an error needs no line.
        if !isInAnswers {
            ShortSection("Sitemaps", items: found.sitemaps.filter { $0.errors > 0 || $0.isPending }, most: 2) { map in
                Row(title: Text(verbatim: URL(string: map.path)?.path() ?? map.path)) { WorkIcon(symbol: "map", tint: (map.errors > 0 ? Hue.red : .gray).tint, size: Space.icon) } detail: {
                    (map.errors > 0 ? Text("\(map.errors) errors").foregroundStyle(Hue.red.words) : map.isPending ? Text("Google has not read it yet") : Text("\(map.pages) pages")).oneLine()
                } end: {} under: {}
            }
        }
        if let through = found.through { Text("Four weeks up to \(day(through)), against the four before. Google counts two or three days later.").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true) }
    }

    private func figure(_ title: LocalizedStringResource, _ one: Measure, _ now: Int, _ before: Int) -> some View {
        Button { withAnimation(Moves.choice) { measure = one } } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.app(.footnote, .medium)).foregroundStyle(theme.secondaryInk)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: short(now)).font(.app(.title3).monospacedDigit()).foregroundStyle(theme.ink).contentTransition(.numericText())
                    Against(now: now, before: before)
                }
                Capsule().fill(theme.hairline).overlay { if measure == one { Capsule().fill(Series.colours[one == .clicks ? 2 : 1]).matchedGeometryEffect(id: "measure", in: space) } }.frame(height: 3)
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(Pressable()).accessibilityElement(children: .combine).accessibilityAddTraits(measure == one ? .isSelected : [])
    }

    private func top(_ one: WebsiteTop, _ title: Text, _ symbol: String) -> some View {
        Row(title: title) { WorkIcon(symbol: symbol, tint: Hue.gray.tint, size: Space.icon) } detail: {
            (one.now.position.map { Text("Seen \(short(one.now.impressions)) times, in place \($0, format: .number.precision(.fractionLength(1)))") } ?? Text("Seen \(short(one.now.impressions)) times")).oneLine()
        } end: { Text(one.now.clicks, format: .number) } under: {}
    }

    private func day(_ text: String) -> String {
        (try? Date(text, strategy: Usage.dayStyle)).map { var style = Date.FormatStyle.dateTime.month(.defaultDigits).day(); style.timeZone = .gmt; return $0.formatted(style) } ?? text
    }
}

/// What this way of being found is, and how the website does.
private struct AimHead: View {
    var site: Website
    var aim: Aim
    @Environment(\.misotoTheme) private var theme
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { if let url = site.url { openURL(url) } } label: {
            HStack(spacing: 14) {
                if site.project.isEmpty { WorkIcon(symbol: "globe", tint: Hue.blue.tint, size: 56) } else { TalkTile(name: site.project, size: 56) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(aim.purpose).font(.app(.title3)).foregroundStyle(theme.ink).fixedSize(horizontal: false, vertical: true)
                    Group { if let sign { sign } else { Awaited(width: 140) } }.font(.app(.subheadline, .medium))
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(.app(.footnote, .semibold)).foregroundStyle(theme.secondaryInk)
            }
            .contentShape(.rect)
        }
        .buttonStyle(Pressable())
    }

    /// Nil before it was looked at.
    private var sign: Sign? {
        guard let readable = site.readable else { return site.problem.isEmpty ? nil : Sign(Text("It did not answer"), "exclamationmark.triangle", .amber) }
        return switch aim.hue(readable) {
        case .red: Sign(Text("Somebody may not read it"), "xmark.circle.fill", .red)
        case .green: Sign(Text("All is in place"), "checkmark.circle.fill", .green)
        default: Sign(Text("Something is missing"), "exclamationmark.circle.fill", .amber)
        }
    }
}

private struct ReadableSide: View {
    var site: Website
    var aim: Aim
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        if let readable = site.readable {
            let readers = aim.readers(readable)
            if aim == .geo {
                VStack(alignment: .leading, spacing: Space.title) {
                    SectionTitle(title: Text("Who may read it"), note: Text(verbatim: "\(readers.count(where: \.may))/\(readers.count)"))
                    HStack(alignment: .top, spacing: 0) { ForEach(readers) { reader($0) } }.padding(.vertical, Space.margin).padding(.horizontal, 6).card()
                }
            }
            // What is missing is what can be done something about. What is there takes one line.
            let there = aim.points.filter(readable.has)
            RowSection("On the website") {
                if aim != .geo { ForEach([true, false], id: \.self) { may in line(of: readers.filter { $0.may == may }.map(\.name), may: may) } }
                ForEach(aim.points.filter { !readable.has($0) }, id: \.self) { point($0, readable) }
                if there.count == 1 { point(there[0], readable) } else if !there.isEmpty {
                    Row(title: Text("In place")) { WorkIcon(symbol: "checkmark", tint: Hue.green.tint, size: Space.icon) } detail: {
                        Text(verbatim: there.map { String(localized: $0.name) }.formatted(.list(type: .and))).oneLine()
                    } end: {} under: {}
                }
            }
        } else if site.problem.isEmpty { Pending() }
    }

    @ViewBuilder
    private func line(of names: [String], may: Bool) -> some View {
        if !names.isEmpty {
            let all = names.formatted(.list(type: .and))
            Row(title: may ? Text("\(all) may read it") : Text("\(all) may not read it")) { WorkIcon(symbol: may ? "eye" : "eye.slash", tint: (may ? Hue.green : .red).tint, size: Space.icon) } detail: {} end: {} under: {}
        }
    }

    private func reader(_ one: WebsiteReadableReader) -> some View {
        VStack(spacing: 8) {
            TechIcon(name: one.name, symbol: "magnifyingglass", size: 44)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: one.may ? "checkmark" : "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 18, height: 18).background((one.may ? Hue.green : .red).tint.ink, in: .circle).offset(x: 5, y: 5)
                }
            Text(verbatim: one.name).font(.app(.caption, .medium)).foregroundStyle(theme.ink).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore).accessibilityLabel(one.may ? Text("\(one.name) may read it") : Text("\(one.name) may not read it"))
    }

    private func point(_ point: WebsitePoint, _ readable: WebsiteReadable) -> some View {
        Row(title: Text(point.name)) { WorkIcon(symbol: point.symbol, tint: (readable.has(point) ? Hue.green : .amber).tint, size: Space.icon) } detail: {
            (point == .structured && readable.has(point) ? Text(verbatim: readable.structured.formatted(.list(type: .and))) : Text(point.purpose)).oneLine()
        } end: {} under: {}
    }
}
