import MisotoComponents
import MisotoTheme
import SwiftUI

/// One machine in pages side by side: how it is, what keeps it busy, what could be newer, and what it works with.
struct MachinePage: View {
    var id: String
    @State var side: Place.Side
    @Environment(AppModel.self) private var app
    @State private var asksToRestart = false
    @State private var problem: String?

    var body: some View {
        let machine = app.control.value?.machines.first { $0.id == id }
        SidePages(selection: $side, choices: Place.Side.allCases.map { .init(value: $0, name: $0.name, symbol: $0.symbol) }, refresh: app.readControl) { side in
            LoadedContent(loaded: app.control) { control, at in
                if let machine { content(side, machine, control, at) } else {
                    EmptyScene("This machine is not known", systemImage: "desktopcomputer.trianglebadge.exclamationmark")
                }
            }
        }
        .named(machine.map { Text(verbatim: $0.name) } ?? Text("Machine"))
        .toolbar {
            if let machine {
                BarItem {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Look again", systemImage: "arrow.clockwise") { tell(.survey(machine: id)) }.disabled(machine.isAsking)
                        Button("Restart \(machine.name)", systemImage: "power", role: .destructive) { asksToRestart = true }
                    }
                }
            }
        }
        .confirms(Text("Restart \(machine?.name ?? "")? What runs there is stopped."), isPresented: $asksToRestart) {
            Button("Restart", role: .destructive) { tell(.restart(machine: id)) }
        }
        .refusal($problem)
        .follows(.control, .vitals(machine: id))
    }

    private func tell(_ deed: Deed) { Task { problem = await whyRefused { try await app.command(deed) } } }

    @ViewBuilder
    private func content(_ side: Place.Side, _ machine: Machine, _ control: Control, _ at: Date) -> some View {
        let vitals = app.vitals[id]?.value
        switch side {
        case .now:
            MachineHead(machine: machine, control: control, at: at)
            if !Ground.namesOnPage { RemoteButtons(machine: machine, control: control) }
            if let problem = [machine.problem, vitals?.problem ?? ""].first(where: { !$0.isEmpty }) {
                Sign(Text(verbatim: problem), "exclamationmark.triangle.fill", .red).font(.app(.subheadline))
            }
            if let now = vitals?.now { MachineNow(machine: machine, now: now, past: vitals?.past ?? []) }
            Whereabouts(machine: machine, at: at)
            if vitals?.now == nil, machine.problem.isEmpty, vitals?.problem.isEmpty != false { Pending(trouble: app.vitals[id]?.trouble) }
        case .processes:
            let processes = vitals?.now?.processes ?? []
            InUse(machine: machine, at: at)
            if !processes.isEmpty { Processes(processes: processes, cores: machine.cores) }
            if let past = vitals?.past, past.count > 1 { History(past: past) }
        case .trees: Worktrees(machines: [machine], at: at)
        case .updates:
            ForEach(control.jobs.filter { $0.target == id && ($0.isGoing || $0.ok == false) }.prefix(1)) { JobCard(job: $0, place: machine.name, at: at) }
            if machine.read == nil { Unread(machine: machine) } else { Updates(machine: machine) }
        case .tools:
            Tools(tools: machine.tools)
            ShortSection("Deployed here", items: (app.deployed.value ?? []).filter { $0.machine == id }, most: 4) { DeployedRow(place: $0, at: at) }
                .follows(.deployed)
            Containers(containers: machine.containers)
            if machine.read == nil { Unread(machine: machine) } else if machine.tools.isEmpty, machine.containers.isEmpty, !machine.isAsking { EmptyScene("Nothing is known of its tools", systemImage: "wrench.and.screwdriver") }
        case .programs: Programs(machine: machine)
        }
    }
}

extension Place.Side {
    fileprivate var name: LocalizedStringResource {
        switch self {
        case .now: "Now"
        case .processes: "In use"
        case .trees: "Worktrees"
        case .updates: "Updates"
        case .tools: "Tools"
        case .programs: "Programs"
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .now: "gauge.with.dots.needle.50percent"
        case .processes: "chart.pie"
        case .trees: "arrow.triangle.branch"
        case .updates: "arrow.up.circle"
        case .tools: "wrench.and.screwdriver"
        case .programs: "sparkles"
        }
    }
}

/// The ways onto the machine itself.
private struct RemoteButtons: View {
    var machine: Machine
    var control: Control
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        if control.canShow(machine) || control.canType(on: machine) {
            HStack(spacing: Space.gap) {
                if control.canShow(machine) { way("Screen", "display", .screen(machine.id)) }
                if control.canType(on: machine) { way("Terminal", "terminal", .terminal(machine.id)) }
            }
        }
    }

    @ViewBuilder
    private func way(_ title: LocalizedStringResource, _ symbol: String, _ remote: Remote) -> some View {
        if Ground.namesOnPage { Button { app.remote = remote } label: { Label { Text(title) } icon: { Image(systemName: symbol) } }.buttonStyle(.quiet).fixedSize() } else { wide(title, symbol, remote) }
    }

    private func wide(_ title: LocalizedStringResource, _ symbol: String, _ remote: Remote) -> some View {
        Button { app.remote = remote } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(Hue.blue.words)
                Text(title).foregroundStyle(theme.ink)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.app(.caption, .semibold)).foregroundStyle(theme.colors.tertiaryInk)
            }
            .font(.app(.callout, .medium)).padding(.horizontal, Space.margin).frame(minHeight: Ground.plain).contentShape(.rect)
        }
        .buttonStyle(Pressable()).card()
    }
}

/// Nothing is known of a machine before it has answered.
private struct Unread: View {
    var machine: Machine

    var body: some View {
        if machine.problem.isEmpty { Pending() } else {
            EmptyScene("\(machine.name) does not answer", systemImage: "wifi.slash", description: Text(verbatim: machine.problem))
        }
    }
}

/// What kind of computer it is. Its name stands in the bar.
private struct MachineHead: View {
    var machine: Machine
    var control: Control
    var at: Date
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: Ground.isTable ? Space.gap : 14) {
            MachineIcon(machine: machine, size: Ground.isTable ? Space.icon : 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: machine.model.isEmpty ? machine.name : machine.model).font(.app(.title3)).foregroundStyle(theme.ink).lineLimit(2)
                HStack(spacing: 5) {
                    Awaited(machine.read == nil && machine.problem.isEmpty ? nil : Text(verbatim: "\(machine.system) \(machine.version)"), width: 130)
                    if let booted = machine.booted {
                        let up = Duration.seconds(max(at.timeIntervalSince(booted), 60)).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 1))
                        Text("· up \(up)")
                    }
                }
                .font(.app(.subheadline).monospacedDigit()).foregroundStyle(theme.secondaryInk).lineLimit(1)
                if machine.needsRestart { Sign(Text("An update waits for a restart"), "arrow.clockwise", .amber).font(.app(.footnote, .medium)) }
            }
            Spacer(minLength: 0)
            if Ground.namesOnPage { RemoteButtons(machine: machine, control: control) }
        }
    }
}

/// What keeps it busy.
private struct Processes: View {
    var processes: [VitalsProcess]
    var cores: Int

    var body: some View {
        ShortSection("Busiest processes", items: processes.sorted { $0.used > $1.used }, most: 3, inset: Ground.sign + Space.gap) { process in
            Row(title: Text(verbatim: process.name), minHeight: Ground.sign) {
                TechIcon(name: process.name, symbol: "gearshape", size: Ground.sign)
            } detail: {
            } end: {
                HStack(spacing: 14) {
                    Text(verbatim: size(process.memory)).fixedSize().font(.app(.subheadline).monospacedDigit()).foregroundStyle(Hue.gray.words)
                    Text("\(process.used, format: .number.precision(.fractionLength(1))) cores").frame(minWidth: 72, alignment: .trailing).contentTransition(.numericText(value: process.used))
                }
            } under: {
                ShareBar(share: min(process.used / Double(max(cores, 1)), 1), hue: .blue)
            }
        }
    }
}

/// What could be newer, and a way to bring it there where that is done from here.
private struct Updates: View {
    var machine: Machine
    @Environment(AppModel.self) private var app

    var body: some View {
        let ours = Set(machine.updates.filter(\.isOurs).map(\.source)).sorted()
        if machine.updates.isEmpty { EmptyScene("Everything is up to date", systemImage: "checkmark.circle") }
        ShortSection("Updates", items: machine.updates.sorted { rank($0) < rank($1) }, most: 6, texts: { [$0.name, $0.source] }) { update in
            Row(title: Text(verbatim: update.name), endsInControl: true) {
                TechIcon(name: update.name, source: update.source, symbol: update.isSecurity ? "lock.shield" : Self.symbol(update.source))
            } detail: {
                Text(verbatim: ([Self.name(update.source)] + [update.old.isEmpty ? update.new : "\(update.old) → \(update.new)"]).filter { !$0.isEmpty }.joined(separator: " · ")).oneLine()
            } end: {
                if update.isOurs {
                    Act("Update", symbol: "arrow.up") { try await app.command(.update(machine: machine.id, source: update.source, name: update.name)) }
                        .labelStyle(.iconOnly).buttonStyle(.quiet).buttonBorderShape(.circle).controlSize(.small)
                } else {
                    Text("At the machine").font(.app(.footnote)).foregroundStyle(Hue.gray.words)
                }
            } under: {
            }
        }
        if !ours.isEmpty {
            if Ground.namesOnPage {
                HStack(spacing: 8) { ForEach(ours, id: \.self) { all($0).buttonStyle(.quiet) } }
            } else {
                RowSection("All at once", inset: 0) {
                    ForEach(ours, id: \.self) { all($0).font(.app(.callout, .medium)).buttonStyle(.plain).padding(.horizontal, Space.margin).frame(maxWidth: .infinity, minHeight: Ground.plain, alignment: .leading) }
                }
            }
        }
        if !machine.automatic.isEmpty {
            Sign(Text("\(machine.automatic.map(Self.name).formatted(.list(type: .and))) updates itself every night"), "moon.stars", .gray).font(.app(.footnote))
        }
    }

    private func all(_ source: String) -> some View {
        Act("Update all from \(Self.name(source))", symbol: "arrow.up.circle") { try await app.command(.update(machine: machine.id, source: source, name: "")) }
    }

    private func rank(_ update: MachineUpdate) -> Int { (update.isSecurity ? 0 : 2) + (update.isOurs ? 0 : 1) }

    private static func name(_ source: String) -> String {
        switch source {
        case "brew": "Homebrew"
        case "cask": "Homebrew Cask"
        case "system": "System"
        case "store": "App Store"
        default: source
        }
    }

    private static func symbol(_ source: String) -> String {
        switch source {
        case "cask", "store": "app.badge"
        case "system": "gearshape"
        default: "shippingbox"
        }
    }
}

private struct Containers: View {
    var containers: [MachineContainer]

    private struct Entry: Identifiable {
        var container: MachineContainer
        var id: String { container.name }
    }

    var body: some View {
        ShortSection("Containers", items: containers.sorted { ($0.isRunning ? 0 : 1, $0.name) < ($1.isRunning ? 0 : 1, $1.name) }.map(Entry.init), most: 4) { each in
            Row(title: Text(verbatim: each.container.name)) { TechIcon(name: each.container.name, source: "docker", symbol: "shippingbox") } detail: { Text(verbatim: each.container.status).oneLine() } end: { Dot(hue: each.container.isRunning ? .green : .gray) } under: {}
        }
    }
}

/// What it builds with, and where another machine has something newer.
private struct Tools: View {
    var tools: [MachineTool]

    private struct Entry: Identifiable {
        var tool: MachineTool
        var id: String { tool.name }
    }

    var body: some View {
        ShortSection("Tools", items: tools.sorted { ($0.behind.isEmpty ? 1 : 0, $0.name) < ($1.behind.isEmpty ? 1 : 0, $1.name) }.map(Entry.init), most: 5) { each in
            Row(title: Text(verbatim: each.tool.name)) {
                TechIcon(name: each.tool.name, symbol: "wrench.and.screwdriver")
            } detail: {
                if !each.tool.behind.isEmpty { Text("Another machine has \(each.tool.behind)").foregroundStyle(Hue.amber.words).oneLine() }
            } end: {
                Text(verbatim: each.tool.version)
            } under: {
            }
        }
    }
}
