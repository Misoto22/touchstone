import MisotoComponents
import MisotoTheme
import SwiftUI

extension Machine {
    /// Which system it runs, as far as that has a mark of its own.
    enum Kind: String {
        case mac = "macos", ubuntu, linux, windows

        init(_ system: String) {
            let name = system.lowercased()
            self = name.contains("mac") ? .mac : name.contains("ubuntu") ? .ubuntu : name.contains("windows") ? .windows : .linux
        }
    }

    /// What kind of computer it is, by what it calls itself. One that runs on a battery is carried about.
    enum Shape {
        case laptop, mini, studio, desktop, tower
    }

    var kind: Kind { Kind(system) }

    var shape: Shape {
        let words = "\(model) \(name)".lowercased()
        if battery != nil || words.contains("book") || words.contains("laptop") { return .laptop }
        if words.contains("mini") || words.contains("nuc") { return .mini }
        if words.contains("studio") { return .studio }
        return kind == .mac ? .desktop : .tower
    }
}

/// The mark of a system, as tall as the words beside it.
struct SystemMark: View {
    var kind: Machine.Kind
    var size: CGFloat?

    var body: some View { if let tech = Tech(kind.rawValue) { TechMark(tech: tech, size: size) } }
}

/// A machine: the kind of computer it is, on the colour of how it is, with the mark of its system in the corner.
struct MachineIcon: View {
    var machine: Machine
    var size: CGFloat = Space.icon
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let tint = (machine.problem.isEmpty ? Hue.gray : .red).tint
        Group {
            switch machine.shape {
            case .laptop: symbol("laptopcomputer")
            case .mini: symbol("macmini.fill")
            case .studio: symbol("macstudio.fill")
            case .desktop: symbol("desktopcomputer")
            case .tower: Image("Tech/tower").resizable().scaledToFit().frame(height: size * 0.54)
            }
        }
        .foregroundStyle(tint.ink).atStart(of: size)
        .plate(tint.soft, size)
        .overlay(alignment: .bottomTrailing) {
            SystemMark(kind: machine.kind, size: size * 0.3)
                .frame(width: size * 0.52, height: size * 0.52)
                .background(theme.colors.surface, in: .circle).overlay { Circle().strokeBorder(theme.hairline) }
                .offset(x: size * (Ground.isTable ? -0.06 : 0.12), y: size * (Ground.isTable ? 0.02 : 0.12))
        }
        .accessibilityHidden(true)
    }

    private func symbol(_ name: String) -> some View { Image(systemName: name).font(.system(size: size * 0.5, weight: .medium)) }
}
