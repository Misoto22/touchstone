import MisotoComponents
import MisotoTheme
import SwiftUI

/// A deployment as a picture: on what it runs, what it is and in which version, and where it answers.
struct DeployedRoute: View {
    var place: Deployed
    var namesProject = false
    var at: Date
    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationLink(value: Place.deployed(place.id)) { Stations(stops: [host, what, address]).padding(.horizontal, Space.margin).padding(.vertical, 12).contentShape(.rect) }.buttonStyle(Pressable())
    }

    private var host: Stations.Stop {
        if let machine = app.control.value?.machines.first(where: { $0.id == place.machine }) {
            return .init(id: 0, mark: .machine(machine), name: Text(verbatim: machine.name), words: Text("Your machine"), notes: [place.services.isEmpty ? "" : String(localized: "\(place.services.count) services")])
        }
        let name = place.host.isEmpty ? place.machine : place.hostName
        return .init(id: 0, mark: .tech(place.host, symbol: place.machine.isEmpty ? "cloud" : "server.rack"), name: name.isEmpty ? Text("Unknown") : Text(verbatim: name), words: place.machine.isEmpty ? Text("Service") : Text("Your machine"))
    }

    /// Green as far as it came out, whatever it answers now.
    private var what: Stations.Stop {
        let (words, hue): (Text, Hue) =
            switch place.state {
            case .failed: (Text("Last deploy failed"), .red)
            case .deploying: (Text("Deploying"), .blue)
            case .stopped: (Text("Stopped"), .gray)
            default: (place.label.isEmpty ? Text("Deployed") : Text(verbatim: place.label), .green)
            }
        let mark: Stations.Mark = namesProject ? .project(place.project) : .symbol(place.services.isEmpty ? "shippingbox" : "square.stack.3d.up")
        return .init(id: 1, mark: mark, name: Text(verbatim: namesProject ? place.project : place.title), words: words, hue: hue, notes: [[hue == .green ? "" : place.label, ago(place.at, at: at)].filter { !$0.isEmpty }.joined(separator: " · ")], isGoing: place.state == .deploying)
    }

    private var address: Stations.Stop {
        if place.isPackage { return .init(id: 2, mark: .symbol("arrow.down.circle"), name: Text("Registry"), words: Text("Published"), hue: .green) }
        let (words, hue): (Text, Hue) =
            switch place.health {
            case .up: (Text("Healthy"), .green)
            case .slow: (Text("Slow"), .amber)
            case .down: (place.reason ?? Text("Does not answer"), .red)
            default: (Text("Not checked"), .gray)
            }
        return .init(
            id: 2, mark: .symbol(hue == .gray ? "questionmark" : place.place.isEmpty ? "waveform.path.ecg" : "globe"), name: place.place.isEmpty ? (hue == .gray ? Text("No address") : Text("Health check")) : Text(verbatim: place.place), words: words, hue: hue, notes: [place.milliseconds.map { "\($0) ms" } ?? ""], isThere: hue != .gray)
    }
}

extension Deployed {
    /// As its maker writes it.
    var hostName: String {
        switch host {
        case "github": "GitHub"
        case "pypi": "PyPI"
        default: host.capitalized
        }
    }

    /// Nobody says whether it answers, and that can be changed: a package has nothing that could answer.
    var isUnchecked: Bool { (health == .unknown || health == .other) && !isPackage }
}

/// What makes the service look whether something answers.
struct UncheckedHint: View {
    var places: [Deployed]
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        if places.contains(where: \.isUnchecked) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "questionmark.circle").imageScale(.small).accessibilityHidden(true)
                Text("Not checked: give the deployment an address, or its container a health check, and it is looked at from here.").fixedSize(horizontal: false, vertical: true)
            }
            .font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
        }
    }
}
