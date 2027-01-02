import MisotoTheme
import SwiftUI

extension View {
    /// A field in the bar to look for something on this page, also with Command-F. It gets wider while it is written in.
    func looksFor(_ words: Binding<String>, prompt: LocalizedStringResource = "Search", always _: Bool = true) -> some View {
        toolbar { BarItem { BarField(words: words, prompt: prompt) } }
    }
}

private struct BarField: View {
    @Binding var words: String
    var prompt: LocalizedStringResource
    @FocusState private var isWriting: Bool
    @State private var isOver = false
    @Environment(\.way) private var way
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(theme.secondaryInk)
            TextField(text: $words) { Text(prompt) }.textFieldStyle(.plain).font(.system(size: 13)).focused($isWriting)
                .onExitCommand { if words.isEmpty { isWriting = false } else { words = "" } }
            if !words.isEmpty { Button("Clear", systemImage: "xmark.circle.fill") { words = "" }.labelStyle(.iconOnly).buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(theme.secondaryInk).transition(.scale(scale: 0.5).combined(with: .opacity)) }
        }
        .padding(.horizontal, 9).frame(width: way.pane != nil && app.desk.isShared ? 150 : isWriting || !words.isEmpty ? 260 : 190, height: 28)
        .background(theme.ink.opacity(isWriting ? 0 : isOver ? 0.08 : 0.05), in: .rect(cornerRadius: 8, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.ink.opacity(isWriting ? 0.22 : 0)) }
        .contentShape(.rect).onTapGesture { isWriting = true }.onHover { isOver = $0 }
        .animation(Moves.choice, value: isWriting).animation(Moves.choice, value: words.isEmpty).animation(Moves.pointer(isOver), value: isOver)
        .background { Button("Search") { isWriting = true }.pressed(by: .find).opacity(0).accessibilityHidden(true) }
    }
}
