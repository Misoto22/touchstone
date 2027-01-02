import MisotoComponents
import MisotoTheme
import SwiftUI

/// What keeps a project running: how a change gets out, what runs in each environment, what has to be looked after, and who does that.
struct ProjectOps: View {
    var project: Project
    var at: Date
    @Environment(AppModel.self) private var app

    var body: some View {
        let places = (app.deployed.value ?? []).filter { $0.project == project.name }
        if let chain = app.chain(of: project.name) { ChainPicture(chain: chain, at: at) } else { Pending(trouble: app.projects.trouble, minHeight: 200) }
        // What a host tells of it more than that stands here, such as Cloudflare.
        ProjectCloudflare(project: project)
        PipelineAgents(project: project)
        if places.count > 1 || project.release != nil { LastMonth(project: project, places: places, at: at).padding(Space.margin).card() }
        UncheckedHint(places: places)
        VStack(alignment: .leading, spacing: Space.title) {
            SectionTitle(title: Text("Upkeep"))
            SmallTiles {
                let holes = project.repositories.flatMap(\.holes), pressing = holes.count(where: \.isPressing), outdated = project.repositories.reduce(0) { $0 + $1.outdated }
                let isKnown = project.repositories.allSatisfy { $0.development != nil }, isUnguarded = project.repositories.contains(where: \.isUnguarded)
                SmallTile(
                    title: Text("Security"), detail: !holes.isEmpty ? (pressing > 0 ? Text("\(pressing) serious") : Text("\(holes.count) holes")) : isUnguarded ? Text("Not watched") : isKnown ? Text("No holes") : nil,
                    hue: pressing > 0 ? .red : !holes.isEmpty ? .amber : .gray, way: .topic(.security, project: project.name)
                ) { WorkIcon(symbol: Topic.security.symbol, tint: (pressing > 0 ? Hue.red : holes.isEmpty ? .gray : .amber).tint, size: Space.icon) }
                SmallTile(title: Text("Packages"), detail: outdated > 0 ? Text("\(outdated) updates") : isKnown ? Text("None wait") : nil, hue: outdated > 0 ? .amber : .gray, way: .topic(.packages, project: project.name)) {
                    WorkIcon(symbol: Topic.packages.symbol, tint: (outdated > 0 ? Hue.amber : .gray).tint, size: Space.icon)
                }
                inStores
                onTheWeb
                SmallTile(title: Text("CI machines"), detail: machines, way: .runners) { TechIcon(name: "actions", symbol: "gearshape.2") }
                if project.parts.contains(where: { $0.part.kind == .ios }) { SmallTile(title: Text("Live preview"), detail: Text("In a simulator"), way: .simulators) { WorkIcon(symbol: "iphone", tint: Hue.gray.tint, size: Space.icon) } }
            }
        }
        let staff = project.staff(.ops)
        if !staff.isEmpty {
            VStack(alignment: .leading, spacing: Space.title) {
                SectionTitle(title: Text("Agents"))
                SmallTiles {
                    ForEach(staff) { agent in
                        let run = agent.latest?.run, state = agent.running.isEmpty ? run?.outcome.map { Text($0.title) } : run.map { Text($0.activity.title) }
                        SmallTile(title: AgentLook(agent.name).title, detail: state ?? Text("Nothing ran yet"), hue: run?.hue == .green ? .gray : run?.hue ?? .gray, way: .agent(agent.name, project: project.name)) { AgentIcon(name: agent.name, size: Space.icon) }
                    }
                }
            }
        }
    }

    /// An app by itself, or how many there are.
    @ViewBuilder
    private var inStores: some View {
        let apps = (app.releases.value?.apps ?? []).filter { $0.project == project.name }
        if let first = apps.first(where: \.needsOwner) ?? apps.first {
            let stop = first.headline
            SmallTile(title: Text("App Store"), detail: apps.count > 1 ? Text("\(apps.count) apps") : stop.map { Text($0.words) } ?? Text("No build yet"), hue: stop?.standing.hue ?? .gray, way: apps.count > 1 ? .releases : .release(first.bundle)) { TechIcon(name: "appstore", symbol: "bag") }
        }
    }

    @ViewBuilder
    private var onTheWeb: some View {
        let sites = (app.websites.value?.sites ?? []).filter { $0.project == project.name }, shut = sites.count { $0.readable?.isShut == true }
        if let first = sites.first {
            SmallTile(title: Text("SEO, AEO, GEO"), detail: shut > 0 ? Text("\(shut) need a look") : sites.count > 1 ? Text("\(sites.count) websites") : Text(verbatim: first.host), hue: shut > 0 ? .red : .gray, way: sites.count > 1 ? .websites : .website(first.host)) {
                WorkIcon(symbol: "magnifyingglass", tint: (shut > 0 ? Hue.red : .blue).tint, size: Space.icon)
            }
        }
    }

    /// On which its CI runs.
    private var machines: Text? {
        let names = Set(project.repositories.map { $0.name.lowercased() }), places = (app.runners.value?.repositories ?? []).filter { names.contains($0.name.lowercased()) }
        let hosts = places.flatMap { place in place.routes.compactMap { route in place.options.first { $0.value == route.value }?.host } }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if hosts.isEmpty { return app.runners.value == nil && app.runners.trouble == nil ? nil : Text("Machines of GitHub") }
        return Text(verbatim: hosts.joined(separator: ", "))
    }
}
