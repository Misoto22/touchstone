import MisotoMotion
import MisotoTheme
import SwiftUI

/// In place of the one of macOS, for the pages that both apps share: what it counts, and less or more at the end of the line.
struct Stepper<Label: View>: View {
    @Binding var value: Int
    var range: ClosedRange<Int>
    var step: Int
    @ViewBuilder var label: Label

    init(value: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1, @ViewBuilder label: () -> Label) { (_value, self.range, self.step, self.label) = (value, range, step, label()) }

    var body: some View {
        HStack(spacing: 12) {
            label.contentTransition(.numericText(value: Double(value)))
            HStack(spacing: 0) {
                turn("minus", -step)
                turn("plus", step)
            }
            .settable()
        }
        .accessibilityElement(children: .combine).accessibilityValue(Text(value, format: .number)).accessibilityAdjustableAction { change($0 == .increment ? step : -step) }
    }

    private func turn(_ symbol: String, _ by: Int) -> some View {
        Button { change(by) } label: { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).frame(width: 28, height: 28).contentShape(.rect) }
            .buttonStyle(.plain).buttonRepeatBehavior(.enabled).disabled(!range.contains(value + by))
    }

    private func change(_ by: Int) { withAnimation(Moves.choice) { value = min(max(value + by, range.lowerBound), range.upperBound) } }
}
