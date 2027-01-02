import MisotoTheme
import SwiftUI

/// On or off: blue where it is on, in a window behind others too.
struct Switch: ToggleStyle {
    @Environment(\.misotoTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.labelsVisibility) private var labels

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                if labels != .hidden {
                    configuration.label
                    Spacer(minLength: 8)
                }
                Capsule().fill(configuration.isOn ? Hue.blue.tint.ink : theme.ink.opacity(0.18)).frame(width: 32, height: 18)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) { Circle().fill(.white).padding(2).shadow(color: .black.opacity(0.15), radius: 1, y: 0.5) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).opacity(isEnabled ? 1 : 0.4).animation(Moves.choice, value: configuration.isOn)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
    }
}
