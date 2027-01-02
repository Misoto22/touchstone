import MisotoComponents
import MisotoTheme
import SwiftUI

extension StoreAppStanding {
    var hue: Hue { switch self { case .none: .gray; case .waiting: .amber; case .going: .blue; case .done: .green; case .failed: .red } }
}

extension StoreAppStation {
    var name: LocalizedStringResource {
        switch self { case .build: "Build"; case .team: "Internal testing"; case .testers: "External testing"; case .review: "App Review"; case .store: "App Store" }
    }
    var symbol: String { switch self { case .build: "hammer"; case .team: "person.2"; case .testers: "person.3"; case .review: "checkmark.seal"; case .store: "bag" } }
}

extension StoreAppStop {
    /// Apple's word for it, as a person would say it.
    var words: LocalizedStringResource {
        switch state {
        case "": station == .store ? "Not released yet" : station == .review ? "Nothing sent yet" : "No build here yet"
        case "VALID": "Ready to test"
        case "PROCESSING": "Apple is processing it"
        case "PROCESSING_EXCEPTION", "FAILED", "INVALID": "Processing failed"
        case "EXPIRED": "Expired"
        case "MISSING_EXPORT_COMPLIANCE", "WAITING_FOR_EXPORT_COMPLIANCE": "Needs export compliance"
        case "IN_EXPORT_COMPLIANCE_REVIEW": "Export compliance in review"
        case "READY_FOR_BETA_TESTING": "Ready to test"
        case "IN_BETA_TESTING": "Testing"
        case "READY_FOR_BETA_SUBMISSION": "Not sent to Beta App Review"
        case "WAITING_FOR_BETA_REVIEW": "Waiting for Beta App Review"
        case "IN_BETA_REVIEW": "In Beta App Review"
        case "BETA_REJECTED": "Rejected by Beta App Review"
        case "BETA_APPROVED": "Approved for testing"
        case "PREPARE_FOR_SUBMISSION": "Being prepared"
        case "READY_FOR_REVIEW": "Ready to send"
        case "WAITING_FOR_REVIEW": "Waiting for review"
        case "IN_REVIEW": "In review"
        case "ACCEPTED", "APPROVED": "Approved"
        case "REJECTED", "NOT_APPROVED": "Rejected"
        case "METADATA_REJECTED": "Metadata rejected"
        case "INVALID_BINARY": "Invalid build"
        case "DEVELOPER_REJECTED": "You took it back"
        case "PENDING_DEVELOPER_RELEASE": "Approved, waits for you"
        case "PENDING_APPLE_RELEASE": "Approved, Apple releases it"
        case "PROCESSING_FOR_DISTRIBUTION": "Going to the App Store"
        case "READY_FOR_DISTRIBUTION", "READY_FOR_SALE": "On sale"
        default: "\(state.replacing("_", with: " ").capitalized)"
        }
    }

    var symbol: String {
        switch standing { case .none: station.symbol; case .waiting: "clock"; case .going: "arrow.triangle.2.circlepath"; case .done: "checkmark"; case .failed: "xmark" }
    }
}

/// How far a version is, in five marks on a line.
struct WayLine: View {
    var way: [StoreAppStop]
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(way) { stop in
                Capsule().fill(stop.standing == .none ? AnyShapeStyle(theme.hairline) : AnyShapeStyle(stop.standing.hue.tint.ink)).frame(height: 5)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The stations of a version below each other, and how each one stands.
private struct WayCard: View {
    var way: [StoreAppStop]
    var at: Date
    @Environment(\.misotoTheme) private var theme
    private static let size: CGFloat = 32

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(way) { stop in
                let isLast = stop.station == way.last?.station
                HStack(alignment: .top, spacing: Space.gap) {
                    mark(stop)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(stop.station.name).font(.app(.callout, .semibold)).foregroundStyle(theme.ink)
                        Text(stop.words).font(.app(.subheadline)).foregroundStyle(stop.standing == .none ? theme.secondaryInk : stop.standing.hue.words)
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(verbatim: stop.version).font(.app(.subheadline, .semibold).monospacedDigit()).foregroundStyle(theme.ink)
                        if let date = stop.at { Text(verbatim: ago(date, at: at)).font(.app(.footnote)).foregroundStyle(theme.secondaryInk) }
                    }
                    .lineLimit(1)
                }
                .padding(.bottom, isLast ? 0 : 20)
                .background(alignment: .topLeading) {
                    if !isLast {
                        Capsule().fill(stop.standing == .done ? AnyShapeStyle(Hue.green.tint.ink.opacity(0.5)) : AnyShapeStyle(theme.hairline))
                            .frame(width: 2).padding(.top, Self.size + 3).padding(.bottom, 3).padding(.leading, Self.size / 2 - 1)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(Space.margin).card()
    }

    private func mark(_ stop: StoreAppStop) -> some View {
        Image(systemName: stop.symbol).font(.system(size: 13, weight: .semibold))
            .foregroundStyle(stop.standing == .none ? theme.secondaryInk : stop.standing.hue.words)
            .symbolEffect(.rotate, options: .repeat(.continuous).speed(0.6), isActive: stop.standing == .going)
            .frame(width: Self.size, height: Self.size).background(stop.standing.hue.tint.soft, in: .circle).accessibilityHidden(true)
    }
}

/// An app in a list: where its newest version is.
struct StoreAppRow: View {
    var app: StoreApp

    var body: some View {
        NavigationLink(value: Place.release(app.bundle)) {
            Row(title: Text(verbatim: app.name), way: .on) { StoreAppTile(app: app) } detail: {
                if !app.problem.isEmpty && app.asked == nil { Text("Apple did not answer").oneLine() } else if app.asked == nil { Awaited(width: 140) } else if let stop = app.headline {
                    Text("\(String(localized: stop.station.name)) · \(String(localized: stop.words))").foregroundStyle(stop.standing.hue.words).oneLine()
                } else { Text("No build yet").oneLine() }
            } end: { Text(verbatim: app.coming.first?.version ?? app.live.first?.version ?? "") } under: { if app.asked != nil { WayLine(way: app.way) } }
        }
        .buttonStyle(Pressable())
    }
}

private struct StoreAppTile: View {
    var app: StoreApp
    var size: CGFloat = Space.icon

    var body: some View { if app.project.isEmpty { TechIcon(name: "appstore", symbol: "bag", size: size) } else { TalkTile(name: app.project, size: size) } }
}

/// What stands where nothing can be read, and what to do about it.
private struct NotReading: View {
    var access: ReleasesAccess

    var body: some View {
        switch access {
        case .ready: EmptyScene("No apps", systemImage: "bag", description: Text("This App Store Connect account has none."))
        case .asking: Pending(minHeight: 240)
        case .off: ToConnect(tech: "appstore", symbol: "link", title: "App Store Connect is not connected", words: "Set `app_store = true` in `machines.toml` on your computer.")
        case .absent: ToConnect(tech: "appstore", symbol: "shippingbox", title: "asc is missing", words: "Touchstone reads App Store Connect with `asc`. Install it on your computer.")
        case .signedOut, .other: ToConnect(tech: "appstore", symbol: "key", title: "App Store Connect needs a key", words: "Run `asc auth login` on your computer. Touchstone only ever reads with it.")
        }
    }
}

/// Every app in Apple's stores, those first that wait for their owner.
struct ReleasesPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Page(refresh: app.readReleases) {
            LoadedContent(loaded: app.releases) { releases, _ in
                if releases.apps.isEmpty { NotReading(access: releases.access) }
                if !releases.problem.isEmpty { Sign(Text("Apple did not answer"), "wifi.exclamationmark", .amber).font(.app(.footnote)) }
                let own = releases.apps.filter(\.needsOwner), rest = releases.apps.filter { !$0.needsOwner }
                ShortSection("Waits for you", items: own, most: 4) { StoreAppRow(app: $0) }
                ShortSection("Apps", items: rest, most: 6, texts: { [$0.name, $0.bundle] }) { StoreAppRow(app: $0) }
            }
        }
        .named("App releases")
        .follows(.releases, .projects)
    }
}

/// One app: the way of its newest version, who tests it, and the builds before.
struct ReleasePage: View {
    var bundle: String
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    private var shown: StoreApp? { app.releases.value?.apps.first { $0.bundle == bundle } }

    var body: some View {
        Page(refresh: app.readReleases) {
            LoadedContent(loaded: app.releases) { _, at in
                if let shown { content(shown, at) } else { EmptyScene("This app is no longer shown", systemImage: "bag") }
            }
        }
        .named(Text("Release"))
        .toolbar { BarItem { BelongsMenu(kind: .app, id: bundle, project: shown?.project ?? "", read: app.readReleases) } }
        .follows(.releases, .projects)
    }

    @ViewBuilder
    private func content(_ one: StoreApp, _ at: Date) -> some View {
        HStack(spacing: 14) {
            StoreAppTile(app: one, size: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: one.name).font(.app(.title3)).foregroundStyle(theme.ink).lineLimit(1)
                Text(verbatim: one.bundle).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        if !one.problem.isEmpty { Sign(Text(verbatim: one.problem), "exclamationmark.triangle", .amber).font(.app(.footnote)) }
        if one.asked == nil { if one.problem.isEmpty { Pending() } } else {
            WayCard(way: one.way, at: at)
            versions(one)
            ShortSection("Testers", items: one.groups, most: 3) { group in
                let row = Row(title: Text(verbatim: group.name), way: URL(string: group.link) == nil ? .nowhere : .on) {
                    WorkIcon(symbol: group.isInternal ? "person.2" : "person.3", tint: Hue.gray.tint, size: Space.icon)
                } detail: {
                    (group.isInternal ? Text("Your team") : group.link.isEmpty ? Text("By invitation") : Text("Anybody with the link")).oneLine()
                } end: {} under: {}
                if let url = URL(string: group.link), url.scheme == "https" { Link(destination: url) { row }.buttonStyle(Pressable()) } else { row }
            }
            ShortSection("Builds", items: one.builds, most: 3) { build in
                Row(title: Text(verbatim: build.label)) { TechIcon(name: "testflight", symbol: "airplane") } detail: {
                    Text(verbatim: [build.uploaded.map { ago($0, at: at) }, build.platform.isEmpty ? nil : Self.platform(build.platform)].compactMap(\.self).joined(separator: " · ")).oneLine()
                } end: {
                    if build.isExpired { Text("Expired").foregroundStyle(theme.secondaryInk).font(.app(.footnote)) } else if let expires = build.expires {
                        Text("\(max(0, Calendar.current.dateComponents([.day], from: at, to: expires).day ?? 0)) days left").font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
                    }
                } under: {}
            }
        }
        if let page = one.page {
            Link(destination: page) { Row(title: Text("Open App Store Connect"), way: .on) { TechIcon(name: "appstore", symbol: "bag") } detail: {} end: {} under: {} }.buttonStyle(Pressable()).rows()
        }
    }

    /// Where an app is on several platforms, which the way above cannot tell apart.
    @ViewBuilder
    private func versions(_ one: StoreApp) -> some View {
        let all = one.coming + one.live
        if Set(all.map(\.platform)).count > 1 {
            RowSection("Versions") {
                ForEach(all, id: \.self) { version in
                    let stop = StoreAppStop(station: .review, standing: .none, state: version.state, version: version.version, at: nil)
                    Row(title: Text(verbatim: version.version)) { TechIcon(name: "appstore", symbol: "bag") } detail: { Text("\(Self.platform(version.platform)) · \(String(localized: stop.words))").oneLine() } end: {} under: {}
                }
            }
        }
    }

    private static func platform(_ name: String) -> String { ["IOS": "iOS", "MAC_OS": "macOS", "TV_OS": "tvOS", "VISION_OS": "visionOS"][name] ?? name }
}

/// Which project an app or a website is shown with.
struct BelongsMenu: View {
    var kind: BelongingKind
    var id: String
    var project: String
    var read: () async -> Void
    @Environment(AppModel.self) private var app
    @State private var problem: String?

    var body: some View {
        Menu("More", systemImage: "ellipsis") {
            Menu("Project", systemImage: "square.stack.3d.up") {
                ForEach((app.projects.value ?? []).map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }, id: \.self) { name in
                    Button { put(name) } label: { if name == project { Label(name, systemImage: "checkmark") } else { Text(verbatim: name) } }
                }
            }
            Button("Find the project by itself", systemImage: "wand.and.sparkles") { put("") }
            Button("Do not show", systemImage: "eye.slash") { put("-") }
        }
        .refusal($problem)
    }

    private func put(_ project: String) {
        Task {
            problem = await whyRefused { try await app.client?.perform(.belongs(belonging: Belonging(kind: kind, id: id, project: project))) }
            await read()
        }
    }
}
