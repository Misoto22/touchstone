import MisotoComponents
import MisotoTheme
import SwiftUI

/// What keeps this Mac there for the phone, what is missing for it, and mending that.
struct ServicePart: View {
    @Environment(Panel.self) private var panel

    var body: some View {
        if panel.serve?.isBehind == true { RestartNote() }
        SettingGroup("Running") {
            ForEach(panel.state?.services ?? []) { ServiceRow(service: $0) }
            if let watch = panel.watch, watch.isInstalled { Pause(watch: watch) }
        }
        if let conditions = panel.conditions {
            SettingGroup("Always reachable", note: panel.missing.isEmpty ? nil : Text("\(panel.missing.count) missing")) {
                ForEach(conditions) { ConditionLine(condition: $0) }
            }
        }
        SettingGroup("Files") {
            if let state = panel.state {
                FileRow(title: "Settings of this Mac", symbol: "gearshape", path: state.machine.path)
                ForEach(state.services.filter(\.isInstalled)) { FileRow(title: $0.name == "serve" ? "Log of the service" : "Log of the agents", symbol: "text.alignleft", path: $0.log) }
                SettingRow(title: Text("Version")) { SettingSign("shippingbox") } detail: {} end: { Text(verbatim: state.version).font(.system(size: 13)) } under: {}
            }
        }
    }
}

/// Some settings count only from the next start of the service.
struct RestartNote: View {
    @Environment(Panel.self) private var panel

    var body: some View {
        SettingRow(title: Text("Your changes count after a restart of the service")) { SettingSign("arrow.clockwise") } detail: {} end: {
            Doing(title: "Restart", symbol: "arrow.clockwise") { try await panel.restart("serve") }
        } under: {}
        .card()
    }
}

private struct ServiceRow: View {
    var service: Panel.Running
    @Environment(Panel.self) private var panel

    private var isServe: Bool { service.name == "serve" }

    var body: some View {
        SettingRow(title: isServe ? Text("Service") : Text("Agents")) {
            SettingSign(isServe ? "antenna.radiowaves.left.and.right" : "sparkles")
        } detail: { detail } end: {
            HStack(spacing: 8) {
                if service.isInstalled {
                    Doing(title: service.isRunning ? "Restart" : "Start", symbol: service.isRunning ? "arrow.clockwise" : "play.fill", question: service.isRunning && !isServe ? "Restart the agents? What they are doing is taken up again." : nil) { try await panel.restart(service.name) }
                    if service.isRunning {
                        Doing(title: "Stop", symbol: "stop.fill", role: .destructive, question: isServe ? "Stop the service? No phone reaches this Mac until it is started again." : "Stop the agents? They begin again with the next start of this Mac.") { try await panel.stop(service.name) }
                    }
                } else {
                    Doing(title: "Turn on", symbol: "power") { try await panel.repair(isServe ? "service" : "agents") }
                }
            }
        } under: {}
    }

    private var detail: Text {
        guard service.isInstalled else { return Text("Not set up") }
        guard service.isRunning, let started = service.started else { return Text("Stopped") }
        return Text("Runs since \(Text(Date(timeIntervalSince1970: started), format: .dateTime.day().month().hour().minute()))")
    }
}

/// How long the agents rest between two rounds.
private struct Pause: View {
    var watch: Panel.Running
    @Environment(Panel.self) private var panel

    var body: some View {
        let now = watch.arguments["--every"]?.last ?? "4h"
        let usual: [(value: String, name: LocalizedStringResource)] = [("1h", "1 hour"), ("2h", "2 hours"), ("4h", "4 hours"), ("8h", "8 hours"), ("1d", "1 day")]
        Choosing(title: "A round every", symbol: "timer", hue: .amber, choices: usual.contains { $0.value == now } ? usual : usual + [(now, "\(now)")], selection: Binding { now } set: { every in
            Task { panel.problem = await whyRefused { try await panel.start("watch", with: ["--every": [every]]) } }
        })
    }
}

private struct ConditionLine: View {
    var condition: LastingCondition
    @Environment(Panel.self) private var panel

    var body: some View {
        SettingRow(title: Text(condition.title)) { condition.icon } detail: {
            if let detail = condition.detail { Text(detail) } else if condition.state == "missing" { Text(verbatim: condition.command).monospaced() }
        } end: {
            if condition.state != "missing" {
                Image(systemName: condition.sign.0).foregroundStyle(condition.sign.1.words).accessibilityLabel(Text(condition.sign.2))
            } else if ["service", "awake", "docker", "agents"].contains(condition.name) {
                Doing(title: "Repair", symbol: "wrench.and.screwdriver") { try await panel.repair(condition.name) }
            } else if condition.name == "tailscale" {
                Link(destination: URL(filePath: "/Applications/Tailscale.app")) { Text("Open Tailscale") }.font(.system(size: 12))
            }
        } under: {}
    }
}

private struct FileRow: View {
    var title: LocalizedStringResource
    var symbol: String
    var path: String

    var body: some View {
        SettingRow(title: Text(title)) { SettingSign(symbol) } detail: {
            Text(verbatim: path.replacing(URL.homeDirectory.path, with: "~", maxReplacements: 1)).lineLimit(1).truncationMode(.middle)
        } end: {
            HStack(spacing: 8) {
                Button("Show in Finder", systemImage: "folder") { ThisSystem.show(path) }
                Button("Open", systemImage: "arrow.up.forward") { ThisSystem.edit(path) }
            }
            .labelStyle(.iconOnly).buttonStyle(.quiet).buttonBorderShape(.circle).controlSize(.small)
        } under: {}
    }
}
