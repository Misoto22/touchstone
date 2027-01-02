import MisotoMotion
import MisotoTheme
import SwiftUI

/// The pages that lie side by side, in one line under the title: an icon and a word each, and a line under the one that is open. Flat,
/// so that it is not taken for the bar at the foot of the app, which leads somewhere else.
struct PageTabs<Value: Hashable>: View {
    struct Choice: Identifiable {
        var value: Value
        var name: LocalizedStringResource
        var symbol: String
        var id: Value { value }
    }

    @Binding var selection: Value
    var choices: [Choice]
    @Namespace private var space
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(.subheadline, 24)
            row(.subheadline, 16)
            row(.footnote, 10)
            ScrollViewReader { reader in
                ScrollView(.horizontal) { row(.subheadline, 22).padding(.horizontal, Space.margin) }
                    .scrollIndicators(.hidden).padding(.horizontal, -Space.margin)
                    .onAppear { reader.scrollTo(selection, anchor: .center) }
                    .onChange(of: selection) { withAnimation(Moves.news) { reader.scrollTo(selection, anchor: .center) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .bottom) { Rectangle().fill(theme.hairline).frame(height: 1).padding(.horizontal, Ground.isTable ? 0 : -Space.margin) }
        .sensoryFeedback(.selection, trigger: selection)
        .accessibilityElement(children: .contain).accessibilityIdentifier("switch")
    }

    private func row(_ style: TypeStyle, _ spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(choices) { choice in
                let isChosen = choice.value == selection
                Button { withAnimation(Moves.choice) { selection = choice.value } } label: {
                    HStack(spacing: 5) {
                        Image(systemName: choice.symbol).font(.system(size: style == .footnote ? 12 : 14, weight: .semibold)).symbolVariant(isChosen ? .fill : .none)
                        Text(choice.name).font(.app(style, .semibold, most: 1.2)).fixedSize()
                    }
                    .foregroundStyle(isChosen ? theme.accent : theme.secondaryInk)
                    .frame(minHeight: Ground.touch)
                    .overlay(alignment: .bottom) { if isChosen { Capsule().fill(theme.accent).frame(height: 2.5).matchedGeometryEffect(id: "line", in: space) } }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).id(choice.value)
                .accessibilityLabel(Text(choice.name)).accessibilityIdentifier("switch.\(choice.name.key)")
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }
}
