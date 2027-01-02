import MisotoMotion
import MisotoTheme
import SwiftUI

/// All that a key does, found by words. What can be done at once is done with a click.
struct KeysLayer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.misotoTheme) private var theme
    @State private var words = ""
    @FocusState private var isWriting: Bool
    private static let edge: CGFloat = 24

    var body: some View {
        let groups = Shortcut.groups.map { group in Shortcut.Group(title: group.title, all: group.all.filter { words.isEmpty || [String(localized: $0.name), String(localized: group.title), $0.signs.joined()].match(words) }) }.filter { !$0.all.isEmpty }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "keyboard").font(.system(size: 14)).foregroundStyle(theme.secondaryInk)
                TextField("Keyboard shortcuts", text: $words).textFieldStyle(.plain).font(.system(size: 16)).focused($isWriting)
                    .onSubmit { if !words.isEmpty, let first = groups.first?.all.first { press(first) } }
                Button("Close", systemImage: "xmark") { dismiss() }.buttonStyle(BarSign(size: 12)).keyboardShortcut(.cancelAction).padding(.trailing, -9)
            }
            .padding(.horizontal, Self.edge).frame(height: 56)
            Rectangle().fill(theme.hairline).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(group.title).font(.system(size: 12)).foregroundStyle(theme.secondaryInk).frame(height: 26).accessibilityAddTraits(.isHeader)
                            ForEach(group.all) { line($0) }
                        }
                    }
                    if groups.isEmpty { Text("No key does that").font(.system(size: 14)).foregroundStyle(theme.secondaryInk).frame(maxWidth: .infinity).padding(.top, 96) }
                }
                .glidesUnderPointer().padding(.horizontal, Self.edge).padding(.top, 14).padding(.bottom, 20).animation(Moves.room, value: words)
            }
            .scrollIndicators(.never)
        }
        .onAppear { isWriting = true }
    }

    @ViewBuilder
    private func line(_ shortcut: Shortcut) -> some View {
        let row = HStack(spacing: 12) {
            Text(shortcut.name).foregroundStyle(theme.ink)
            Spacer(minLength: 12)
            KeyCaps(signs: shortcut.signs)
        }
        .font(.system(size: 14)).lineLimit(1).frame(height: 34).contentShape(.rect)
        if shortcut.isOfPage || !app.can(shortcut) { row.accessibilityElement(children: .combine) } else {
            Button { press(shortcut) } label: { row.padding(.horizontal, 10).answersPointer() }.buttonStyle(.plain).padding(.horizontal, -10)
        }
    }

    private func press(_ shortcut: Shortcut) {
        dismiss()
        guard !shortcut.isOfPage, shortcut != .keys, app.can(shortcut) else { return }
        app.press(shortcut)
    }
}

/// Keys as they are drawn on a keyboard.
struct KeyCaps: View {
    var signs: [String]
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(signs, id: \.self) { Text(verbatim: $0).font(.system(size: 11)).padding(.horizontal, 5).frame(minWidth: 20, minHeight: 18).overlay { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(theme.hairline) } }
        }
        .foregroundStyle(theme.secondaryInk).accessibilityElement(children: .combine)
    }
}
