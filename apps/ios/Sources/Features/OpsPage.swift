import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// What keeps all projects running: four questions, what to do first, how a change gets to people in each, and what runs in the environments.
struct OpsPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Page("Ops", refresh: app.readProjects) {
            LoadedContent(loaded: app.projects) { projects, at in
                let places = projects.flatMap(\.repositories)
                Lead(sentence: sentence(places), facts: unknown(places))
                ShortSection("From commit to people", items: app.chains.sorted { ($0.rank, $0.project) < ($1.rank, $1.project) }, most: 6, texts: { [$0.project] }) { ChainRow(chain: $0) }
                Standing(places: places, at: at)
                // What fails stands in the ways above already.
                ShortSection("Do these first", items: app.outlook.matters.filter { $0.isOps && !$0.isFailing }, most: 4, texts: { [$0.project, $0.sentence] }) { matter in
                    NavigationLink(value: matter.way) { MatterRow(matter: matter, namesProject: true) }.buttonStyle(Pressable())
                }
                group("Environments") {
                    let places = app.deployed.value, ill = (places ?? []).count(where: \.isIll), apps = app.releases.value?.apps, waiting = (apps ?? []).count(where: \.needsOwner)
                    SmallTile(title: Text("Deployments"), detail: ill > 0 ? Text("\(ill) need a look") : count(places?.count, app.deployed.trouble), hue: ill > 0 ? .red : .gray, way: .deployments) { WorkIcon(symbol: "globe", tint: (ill > 0 ? Hue.red : .gray).tint, size: Space.icon) }
                    SmallTile(title: Text("App releases"), detail: waiting > 0 ? Text("\(waiting) wait for you") : count(apps?.count, app.releases.trouble), hue: waiting > 0 ? .amber : .gray, way: .releases) { TechIcon(name: "appstore", symbol: "bag") }
                }
                group("Reach and upkeep") {
                    let sites = app.websites.value?.sites, shut = (sites ?? []).count { $0.readable?.isShut == true }
                    SmallTile(title: Text("CI machines"), detail: Text("Who runs which jobs"), way: .runners) { TechIcon(name: "actions", symbol: "gearshape.2") }
                    SmallTile(title: Text("SEO, AEO, GEO"), detail: shut > 0 ? Text("\(shut) need a look") : count(sites?.count, app.websites.trouble), hue: shut > 0 ? .red : .gray, way: .websites) { WorkIcon(symbol: "magnifyingglass", tint: (shut > 0 ? Hue.red : .blue).tint, size: Space.icon) }
                    if app.cloudflare.value?.isOn == true {
                        SmallTile(title: Text("Cloudflare"), detail: app.cloudflare.value?.bills.map { Text(verbatim: dollars($0.map(\.total).reduce(0, +))) } ?? Text("Usage and costs"), way: .cloudflare) { TechIcon(name: "cloudflare", symbol: "cloud") }
                    }
                }
            }
        }
        .follows(.projects, .deployed, .releases, .runners, .cloudflare, .websites)
    }

    private func group(_ title: LocalizedStringResource, @ViewBuilder _ tiles: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.title) {
            SectionTitle(title: Text(title))
            SmallTiles(tiles: tiles)
        }
    }

    private func count(_ number: Int?, _ trouble: Trouble?) -> Text? { number.map { Text("\($0) in all") } ?? (trouble == nil ? nil : Text("Could not be read")) }

    private func sentence(_ places: [Repository]) -> Text {
        let failing = places.count { !$0.failing.isEmpty }, serious = places.flatMap(\.holes).count(where: \.isPressing)
        return switch (failing, serious) {
        case (0, 0): Text("Everything runs.")
        case (0, _): Text("CI passes everywhere. \(serious) packages have a serious hole.")
        case (_, 0): Text("CI fails in \(failing) repositories.")
        default: Text("CI fails in \(failing) repositories, \(Text("\(serious) packages have a serious hole")).")
        }
    }

    private func unknown(_ places: [Repository]) -> Text? {
        let count = places.count { !$0.isKnown }
        return count > 0 ? Text("\(count) repositories not read yet") : Text("\(places.count) repositories")
    }
}

/// Nothing was found, which is good only where everything was read.
struct Nothing: View {
    var words: LocalizedStringResource
    var unknown: Int

    var body: some View {
        EmptyScene {
            Label { Text(words) } icon: { Image(systemName: unknown == 0 ? "checkmark.circle" : "questionmark.circle") }
        } words: {
            if unknown > 0 { Text("As far as it is known: GitHub has not told everything about \(unknown) repositories.") }
        }
    }
}

/// Where no hole is told because GitHub does not look. Each leads to where that is switched on.
struct Unguarded: View {
    var places: [Repository]

    var body: some View {
        ShortSection("Alerts are off", items: places.filter(\.isUnguarded)) { place in
            if let url = URL(string: "https://github.com/\(place.repository)/settings/security_analysis") {
                Link(destination: url) {
                    Row(title: Text(verbatim: place.name), way: .on) {
                        ProjectTile(place)
                    } detail: {
                        Text("Turn on Dependabot alerts on GitHub").oneLine()
                    } end: {
                    } under: {
                    }
                }
                .buttonStyle(Pressable())
            }
        }
    }
}
