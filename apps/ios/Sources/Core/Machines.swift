import Foundation

// What the pages ask of machines besides what the core has worked out already.

extension Control {
    func canShow(_ machine: Machine) -> Bool { reach?.screens == true && machine.kind == .mac }
    func canType(on _: Machine) -> Bool { reach?.terminals == true }

    /// Of a machine or a simulator.
    func name(of target: String) -> String {
        machines.first { $0.id == target }?.name ?? simulators.first { $0.udid == target }?.name ?? ""
    }
}

extension Machine: Identifiable {
    /// Of its processors, from 0 to 1.
    var effort: Double { cores > 0 ? min(load / Double(cores), 1) : 0 }
    var memory: Double { memoryTotal > 0 ? memoryUsed / memoryTotal : 0 }
    var disk: Double { diskTotal > 0 ? diskUsed / diskTotal : 0 }
}

extension MachineUpdate: Identifiable { public var id: String { "\(source) \(name)" } }

extension Simulator: Identifiable { public var id: String { udid } }
extension SimulatorSystem: Identifiable {}
extension SimulatorSystemModel: Identifiable {}
extension SimulatorInstalled: Identifiable {}
extension Buildable: Identifiable {}
extension Job: Identifiable { var isGoing: Bool { ok == nil } }

extension VitalsProcess: Identifiable { public var id: String { name } }

extension VitalsNow {
    var memoryShare: Double? { share(memory, of: memoryTotal) }
    var diskShare: Double? { share(disk, of: diskTotal) }

    private func share(_ part: Double?, of whole: Double?) -> Double? {
        guard let part, let whole, whole > 0 else { return nil }
        return part / whole
    }
}

extension UsesShare: Identifiable { public var id: String { "\(kind) \(name) \(project) \(session)" } }
extension UsesKept: Identifiable { public var id: String { name } }
extension Studio: Identifiable {}
extension StudioModel: Identifiable {}
extension Setup: Identifiable {}
extension LocalMachine: Identifiable { public var id: String { machine } }
extension LocalServer: Identifiable { public var id: String { url } }
extension LocalModel: Identifiable { public var id: String { name } }
extension StudioWork: Identifiable {}

extension LastingCondition: Identifiable { public var id: String { name } }
extension Lasting { var missing: Int { conditions.count { $0.state == "missing" } } }

extension MacScreenDisplay: Identifiable {}

/// A machine that is used from here: what is on its screen, or a terminal on it.
enum Remote: Hashable, Codable, Identifiable {
    case screen(String), terminal(String)

    var id: Self { self }
}
