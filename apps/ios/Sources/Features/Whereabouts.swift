import CoreLocation
import MapKit
import MisotoComponents
import MisotoTheme
import SwiftUI

/// Roughly where a machine stands, and how it is reached. The city is that of the nearest relay, so no address is told to anybody.
struct Whereabouts: View {
    var machine: Machine
    var at: Date
    @Environment(\.misotoTheme) private var theme

    private var network: MachineNetwork { machine.network }

    var body: some View {
        if !network.near.isEmpty || !network.address.isEmpty {
            RowSection("Place and network", note: clock) {
                if let latitude = network.latitude, let longitude = network.longitude {
                    let city = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
                    Map(initialPosition: .region(.init(center: city, latitudinalMeters: 90_000, longitudinalMeters: 90_000)), interactionModes: []) {
                        Annotation(coordinate: city) { MachineIcon(machine: machine, size: 30).shadow(color: .black.opacity(0.2), radius: 5, y: 2) } label: { Text("Near \(network.near)") }
                    }
                    .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
                    .frame(height: 128).clipShape(.rect(cornerRadius: 14, style: .continuous))
                    .allowsHitTesting(false)
                    .accessibilityElement().accessibilityLabel(Text("Near \(network.near)"))
                }
                if !network.address.isEmpty {
                    Row(title: kind) { WorkIcon(symbol: network.kind == .wifi ? "wifi" : "cable.connector", tint: Hue.blue.tint, size: Space.icon) } detail: { Text(verbatim: network.address).oneLine() } end: {
                        if network.speed > 0 { Text(verbatim: network.speed >= 1000 ? "\((Double(network.speed) / 1000).formatted()) Gb/s" : "\(network.speed) Mb/s") }
                    } under: {}
                }
                if !network.tailnet.isEmpty {
                    Row(title: way) { TechIcon(name: "tailscale", symbol: "point.3.filled.connected.trianglepath.dotted") } detail: { Text(verbatim: network.tailnet).oneLine() } end: {
                        if let took = network.milliseconds { Text("\(took.formatted(.number.precision(.fractionLength(0)))) ms").monospacedDigit() }
                    } under: {}
                }
            }
        }
    }

    private var kind: Text {
        switch network.kind {
        case .wifi: Text("Wi-Fi")
        case .cable: Text("Cable")
        case .other: Text("Network")
        }
    }

    private var way: Text {
        if machine.isHere { return Text("Tailscale") }
        if network.milliseconds == nil { return Text("Tailscale, no answer") }
        return network.relay.isEmpty ? Text("Tailscale, straight") : Text("Tailscale, through \(network.relay)")
    }

    /// What time it is there.
    private var clock: Text? {
        TimeZone(identifier: network.zone).map { zone in
            var style = Date.FormatStyle(date: .omitted, time: .shortened)
            style.timeZone = zone
            return Text("\(at.formatted(style)) there")
        }
    }
}
