import MisotoMotion
import MisotoTheme
import SwiftUI

/// What a list is narrowed to, one of a few in a row. The tint moves from the one before to the one that is chosen, and what is
/// chosen comes into sight.
struct Pills<Value: Hashable, Mark: View>: View {
    struct Choice: Identifiable {
        var value: Value
        var name: Text
        var id: Value { value }
    }

    @Binding var selection: Value
    var choices: [Choice]
    @ViewBuilder var mark: (Value) -> Mark
    @Namespace private var space
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        ScrollViewReader { reader in
            // A mouse cannot swipe: with one, all of them are in sight.
            if Ground.isTable { FlowLine(spacing: 8) { ForEach(choices) { pill($0) } } } else { ScrollView(.horizontal) {
                HStack(spacing: 8) { ForEach(choices) { pill($0) } }
            }
            .scrollIndicators(.never)
            .onAppear { reader.scrollTo(selection, anchor: .center) }
            .contentMargins(.horizontal, Space.margin, for: .scrollContent).padding(.horizontal, -Space.margin)
            .onChange(of: selection) { withAnimation(Moves.news) { reader.scrollTo(selection, anchor: .center) } }
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func pill(_ choice: Choice) -> some View {
        let isChosen = choice.value == selection, shape = RoundedRectangle(cornerRadius: Ground.corner, style: .continuous)
        return Button { withAnimation(Moves.choice) { selection = choice.value } } label: {
            HStack(spacing: 6) {
                mark(choice.value)
                choice.name.lineLimit(1)
            }
            .font(.app(.subheadline, .semibold)).foregroundStyle(isChosen ? theme.accent : theme.secondaryInk)
            .padding(.horizontal, 13).frame(minHeight: Ground.button)
            .background {
                shape.fill(Ground.pill).overlay { shape.strokeBorder(theme.hairline, lineWidth: Ground.line) }
                if isChosen { shape.fill(theme.accent.opacity(0.16)).matchedGeometryEffect(id: "chosen", in: space) }
            }
            .frame(minHeight: Ground.touch).contentShape(.rect)
        }
        .buttonStyle(Pressable()).id(choice.value)
        // Above the others while the tint crosses them.
        .zIndex(isChosen ? 1 : 0)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
