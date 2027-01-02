import MisotoComponents
import MisotoTheme
import SwiftUI

/// The owner's machines and how each of them is, and the simulators and apps on the one that runs the service.
struct MachinesPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Page("Machines", refresh: app.readControl) {
            LoadedContent(loaded: app.control) { control, at in
                Lead(sentence: sentence(control), facts: facts(control))
                MachineShelf {
                    ForEach(control.machines) { machine in
                        NavigationLink(value: Place.machine(machine.id)) { MachineCard(machine: machine, now: app.vitals[machine.id]?.value?.now) }.buttonStyle(Pressable())
                            .follows(.vitals(machine: machine.id))
                    }
                }
                GoingOn(going: control.going, namesPlace: true, showsScene: false, at: at)
                let on = control.simulators.filter(\.isOn)
                SimulatorStrip(title: "Simulators on", simulators: on, jobs: control.jobs)
                Elsewhere("Simulators and apps") {
                    way(.simulators, "All simulators", "iphone.gen3", Text("\(control.simulators.count) simulators"))
                    way(.apps, "Apps to build", "hammer", Text("\(control.apps.count) apps"))
                }
            }
        }
        .toolbar { BarItem { NewButton() } }
        .follows(.control)
    }

    private func way(_ place: Place, _ title: LocalizedStringResource, _ symbol: String, _ detail: Text) -> some View {
        NavigationLink(value: place) {
            Row(title: Text(title), way: .on) { WorkIcon(symbol: symbol, tint: Hue.gray.tint, size: 40) } detail: { detail.oneLine() } end: {} under: {}
        }
        .buttonStyle(Pressable())
    }

    private func sentence(_ control: Control) -> Text {
        let lost = control.machines.filter { !$0.problem.isEmpty }, restart = control.machines.count(where: \.needsRestart)
        if let first = lost.first { return lost.count == 1 ? Text("\(first.name) does not answer.") : Text("\(lost.count) machines do not answer.") }
        let unread = control.machines.count { $0.read == nil }
        if unread > 0 { return Text("\(control.machines.count - unread) of \(control.machines.count) machines have answered.") }
        return restart > 0 ? Text("\(restart) machines need a restart.") : Text("All machines are up.")
    }

    /// Nil where not all is known.
    private func facts(_ control: Control) -> Text? {
        let updates = control.machines.reduce(0) { $0 + $1.updates.count }
        return updates > 0 ? Text("\(updates) updates wait") : control.machines.allSatisfy { $0.read != nil } ? Text("Everything is up to date") : nil
    }
}

/// What a machine is measured by, and how it stands.
struct MachineStand {
    var machine: Machine
    /// Nil until it was asked, or where it does not say.
    var now: VitalsNow?

    var meters: [(measure: Measure, share: Double)] {
        var all: [(Measure, Double)] = [
            (.processor, now?.processor ?? machine.effort), (.memory, now?.memoryShare ?? machine.memory), (.disk, now?.diskShare ?? machine.disk),
        ]
        if let graphics = now?.graphics ?? machine.graphics?.used { all.append((.graphics, graphics)) }
        return all
    }

    var celsius: Double? { now?.celsius ?? now?.graphicsCelsius }

    @MainActor @ViewBuilder
    var detail: some View {
        if !machine.problem.isEmpty { Text(verbatim: machine.problem).foregroundStyle(Hue.red.words) } else if machine.read == nil { Awaited(width: 110) } else {
            HStack(spacing: 5) {
                Text(verbatim: "\(machine.system) \(machine.version)")
                if machine.needsRestart { Text("· \(Text("Needs a restart").foregroundStyle(Hue.amber.words))") } else if !machine.updates.isEmpty {
                    Text("· \(Text("\(machine.updates.count) updates"))")
                }
            }
        }
    }
}
