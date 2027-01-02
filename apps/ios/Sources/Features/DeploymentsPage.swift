import MisotoComponents
import MisotoTheme
import SwiftUI

extension Deployed {
    /// What answers, in a word with its mark.
    var sign: Sign {
        switch (state, health) {
        case (.deploying, _): Sign(Text("Deploying"), "arrow.up.circle", .blue)
        case (.failed, _): Sign(Text("Last deploy failed"), "xmark.circle.fill", .red)
        case (.stopped, _): Sign(Text("Stopped"), "stop.circle", .gray)
        case (_, .down): Sign(Text("Does not answer"), "exclamationmark.triangle.fill", .red)
        case (_, .slow): Sign(Text("Slow"), "tortoise", .amber)
        case (_, .up): Sign(Text("Healthy"), "checkmark.circle.fill", .green)
        // What lies in a registry has nothing that could answer.
        case _ where isPackage: Sign(Text("Published"), "checkmark.circle.fill", .green)
        default: Sign(Text("Not checked"), "questionmark.circle", .gray)
        }
    }

    /// Why its address does not answer, where that is known.
    var reason: Text? {
        switch fault {
        case "": nil
        case "dns": Text("Its name leads nowhere")
        case "tls": Text("No valid certificate")
        case "timeout": Text("No answer in time")
        case "refused": Text("It refuses connections")
        // These Cloudflare says of the server behind it.
        case "525", "526": Text("No secure connection to the server behind Cloudflare (\(fault))")
        case "521", "522", "523": Text("Cloudflare does not reach the server behind it (\(fault))")
        case "404", "410": Text("Nothing is at this address (\(fault))")
        case "other": Text("No usable answer")
        default: Text("The server answers with an error (\(fault))")
        }
    }

    var isPackage: Bool { host == "pypi" || host == "npm" }
    var isIll: Bool { state == .failed || health == .down }
    /// A commit as people write it, where it has no version.
    var label: String { version.isEmpty ? String(commit.prefix(7)) : version }
    var place: String { URL(string: url)?.host() ?? "" }

    var title: String { service.isEmpty ? stage : service }
    /// Who it is for.
    var stage: String { stageName(environment) }
}

/// An environment as people write it.
func stageName(_ environment: String) -> String {
    switch environment.lowercased() {
    case "production", "prod": "Production"
    case "staging", "stage": "Staging"
    case "github-pages": "GitHub Pages"
    case "pypi": "PyPI"
    case "testflight": "TestFlight"
    case "containers": "Containers"
    default: environment
    }
}

/// Who runs it: the machine it is on, or the service.
private struct HostIcon: View {
    var place: Deployed
    @Environment(AppModel.self) private var app

    var body: some View {
        if let machine = app.control.value?.machines.first(where: { $0.id == place.machine }) { MachineIcon(machine: machine, size: Space.icon) } else { TechIcon(name: place.host, symbol: "globe") }
    }
}

/// A deployment on the page of its machine: of what, which version since when, and how it is.
struct DeployedRow: View {
    var place: Deployed
    var at: Date

    var body: some View {
        NavigationLink(value: Place.deployed(place.id)) {
            Row(title: Text(verbatim: place.project), way: .on) {
                TalkTile(name: place.project)
            } detail: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: [place.title, place.label, ago(place.at, at: at)].filter { !$0.isEmpty }.joined(separator: " · ")).oneLine()
                    place.sign.font(.app(.footnote, .medium))
                }
            } end: {
            } under: {
            }
        }
        .buttonStyle(Pressable())
    }
}

/// A deployment under its environment: where it answers or what it is called, on what it runs, and how it is.
struct EnvironmentRow: View {
    var place: Deployed
    var at: Date
    @Environment(AppModel.self) private var app

    var body: some View {
        let machine = app.control.value?.machines.first { $0.id == place.machine }
        NavigationLink(value: Place.deployed(place.id)) {
            Row(title: Text(verbatim: place.place.isEmpty ? place.title : place.place), way: .on) {
                if let machine { MachineIcon(machine: machine, size: Space.icon) } else { HostIcon(place: place) }
            } detail: {
                (place.reason ?? Text(verbatim: [machine?.name ?? place.hostName, place.label, ago(place.at, at: at)].filter { !$0.isEmpty }.joined(separator: " · "))).oneLine()
            } end: {
                VStack(alignment: .trailing, spacing: 2) {
                    place.sign.font(.app(.footnote, .medium))
                    if let took = place.milliseconds { Text("\(took) ms").font(.app(.caption)).monospacedDigit().foregroundStyle(Hue.gray.words) }
                }
            } under: {
            }
        }
        .buttonStyle(Pressable())
    }
}

/// Everything that runs somewhere, what is ill first.
struct DeploymentsPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Page(refresh: app.readDeployed) {
            LoadedContent(loaded: app.deployed) { places, at in
                if places.isEmpty { EmptyScene("Nothing is deployed", systemImage: "globe", description: Text("Deployments on GitHub, Workers at Cloudflare and containers on your machines show up here.")) }
                let ill = places.filter(\.isIll), sites = places.filter { !$0.isIll && $0.machine.isEmpty }
                ShortSection("Needs a look", items: ill, most: 3, inset: 0) { DeployedRoute(place: $0, namesProject: true, at: at) }
                ShortSection("On your machines", items: places.filter { !$0.isIll && !$0.machine.isEmpty }, most: 3, inset: 0) { DeployedRoute(place: $0, namesProject: true, at: at) }
                ShortSection("On services", items: sites.sorted { $0.at > $1.at }, most: 4, inset: 0, texts: { [$0.project, $0.environment] }) { DeployedRoute(place: $0, namesProject: true, at: at) }
                UncheckedHint(places: places)
            }
        }
        .named("Deployments")
        .follows(.deployed, .control, .projects)
    }
}

/// One deployment: whether it answers, what runs, and the services it consists of.
struct DeployedPage: View {
    var id: String
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Page(refresh: app.readDeployed) {
            LoadedContent(loaded: app.deployed) { places, at in
                if let place = places.first(where: { $0.id == id }) { content(place, at) } else { EmptyScene("This is no longer deployed", systemImage: "globe") }
            }
        }
        .named(Text("Deployment"))
        .follows(.deployed, .control, .projects)
    }

    @ViewBuilder
    private func content(_ place: Deployed, _ at: Date) -> some View {
        HStack(spacing: 14) {
            TalkTile(name: place.project, size: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: place.project).font(.app(.title3)).foregroundStyle(theme.ink).lineLimit(1)
                place.sign.font(.app(.subheadline, .medium))
            }
            Spacer(minLength: 0)
        }
        RowSection("What runs") {
            // Cloudflare does not say which.
            if !place.label.isEmpty { fact(Text("Version"), "tag", Text(verbatim: place.label), to: commit(place)) }
            fact(Text("Deployed"), "clock", Text("\(ago(place.at, at: at)), \(place.at.formatted(date: .abbreviated, time: .shortened))"))
            if let machine = app.control.value?.machines.first(where: { $0.id == place.machine }) {
                NavigationLink(value: Place.machine(machine.id)) {
                    Row(title: Text(verbatim: machine.name), way: .on) { MachineIcon(machine: machine, size: Space.icon) } detail: { Text("The machine it runs on").oneLine() } end: {} under: {}
                }
                .buttonStyle(Pressable())
            } else {
                Row(title: Text(verbatim: place.stage)) { HostIcon(place: place) } detail: { Text("Environment").oneLine() } end: {} under: {}
            }
            if let url = URL(string: place.url), url.scheme == "https" {
                Link(destination: url) {
                    Row(title: Text(verbatim: place.place), way: .on) { WorkIcon(symbol: "globe", tint: Hue.gray.tint, size: Space.icon) } detail: {
                        (place.reason ?? place.milliseconds.map { Text("Answered in \($0) ms") } ?? Text("Its address")).oneLine()
                    } end: {} under: {}
                }
                .buttonStyle(Pressable())
            }
            if let url = URL(string: place.log), url.scheme == "https" {
                Link(destination: url) { Row(title: Text("Deployment log"), way: .on) { TechIcon(name: "actions", symbol: "text.alignleft") } detail: {} end: {} under: {} }.buttonStyle(Pressable())
            }
        }
        if !place.isPackage { DeployButton(project: place.project, wish: DeployWish(repository: place.repository, environment: place.environment), title: "Deploy another version").font(.app(.callout, .medium)) }
        ShortSection("Services", items: place.services, most: 5) { service in
            Row(title: Text(verbatim: service.name)) {
                TechIcon(name: service.image.split(separator: "/").last.map { String($0.prefix { $0 != ":" && $0 != "@" }) } ?? "", source: "docker", symbol: "shippingbox")
            } detail: {
                Text(verbatim: service.status).oneLine()
            } end: {
                Dot(hue: !service.isRunning ? .gray : service.health == "unhealthy" ? .red : .green)
            } under: {
            }
        }
        if place.isUnchecked {
            Text("Nothing says whether it answers: it has no address here and no health check.").font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
        }
    }

    private func commit(_ place: Deployed) -> URL? { place.commit.isEmpty ? nil : URL(string: "https://github.com/\(place.repository)/commit/\(place.commit)") }

    @ViewBuilder
    private func fact(_ title: Text, _ symbol: String, _ words: Text, to url: URL? = nil) -> some View {
        let row = Row(title: title, way: url == nil ? .nowhere : .on) { WorkIcon(symbol: symbol, tint: Hue.gray.tint, size: Space.icon) } detail: { words.oneLine() } end: {} under: {}
        if let url { Link(destination: url) { row }.buttonStyle(Pressable()) } else { row }
    }
}
