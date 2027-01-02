import MisotoTheme
import SwiftUI

/// Words that are looked for in what is open, be it text or the pages of a PDF, and which of the places is in sight.
@MainActor @Observable
final class PageSearch {
    var isOpen = false { didSet { if !isOpen { end() } } }
    var words = "" { didSet { if words != oldValue { seek(words) } } }
    /// What takes their place.
    var others = ""
    var isReplacing = false
    private(set) var count = 0
    /// The one that is in sight.
    private(set) var at = 0
    /// What is open looks itself, and says what it found.
    @ObservationIgnored var seek: (String) -> Void = { _ in }
    @ObservationIgnored var show: (Int) -> Void = { _ in }
    /// Nil where it is only to be read. True: all of them.
    var replace: ((String, Bool) -> Void)?

    func found(_ count: Int, near at: Int = 0) {
        (self.count, self.at) = (count, min(at, max(count - 1, 0)))
        if count > 0 { show(self.at) }
    }

    /// There are so many now, and nothing is to move.
    func stands(_ count: Int) { (self.count, at) = (count, min(at, max(count - 1, 0))) }

    func step(_ by: Int) {
        guard count > 0 else { return }
        at = (at + by + count) % count
        show(at)
    }

    private func end() {
        (isReplacing, count, at) = (false, 0, 0)
        seek("")
    }

    /// Opened again, it looks for the same.
    func open() {
        withAnimation(Moves.room) { isOpen = true }
        if !words.isEmpty { seek(words) }
    }
}

/// The field for it, over the top of the page.
struct SearchStrip: View {
    @Bindable var search: PageSearch
    @FocusState private var isWriting: Bool
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if search.replace != nil {
                    sign("Replace", "chevron.right") { withAnimation(Moves.room) { search.isReplacing.toggle() } }.rotationEffect(.degrees(search.isReplacing ? 90 : 0))
                }
                field($search.words, "Find", "magnifyingglass").focused($isWriting).onSubmit { search.step(1); isWriting = true }.accessibilityIdentifier("find")
                Text(search.words.isEmpty ? "" : search.count == 0 ? "None" : "\(search.at + 1) of \(search.count)")
                    .font(.app(.caption)).monospacedDigit().foregroundStyle(theme.secondaryInk).contentTransition(.numericText()).frame(minWidth: 56)
                sign("Previous one", "chevron.up") { search.step(-1) }.disabled(search.count == 0)
                sign("Next one", "chevron.down") { search.step(1) }.disabled(search.count == 0)
                sign("Close", "xmark") { withAnimation(Moves.room) { search.isOpen = false } }.keyboardShortcut(.cancelAction)
            }
            if search.isReplacing, let replace = search.replace {
                HStack(spacing: 6) {
                    field($search.others, "Replace with", "pencil").padding(.leading, 34)
                    Button("Replace") { replace(search.others, false) }.buttonStyle(.quiet)
                    Button("All") { replace(search.others, true) }.buttonStyle(.quiet)
                }
                .disabled(search.count == 0).transition(.opacity)
            }
        }
        .font(.app(.footnote, .medium)).padding(8).frame(maxWidth: 460).floats(in: .rect(cornerRadius: 12, style: .continuous))
        .animation(Moves.choice, value: search.at).animation(Moves.choice, value: search.count)
        .onAppear { isWriting = true }
    }

    private func field(_ words: Binding<String>, _ prompt: LocalizedStringKey, _ symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.app(.caption)).foregroundStyle(theme.secondaryInk)
            TextField(prompt, text: words).textFieldStyle(.plain).font(.app(.subheadline)).textInputAutocapitalization(.never).autocorrectionDisabled()
        }
        .padding(.horizontal, 9).frame(height: Ground.button).background(theme.ink.opacity(0.05), in: .rect(cornerRadius: 8, style: .continuous))
    }

    private func sign(_ name: LocalizedStringKey, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(name, systemImage: symbol, action: action).labelStyle(.iconOnly).buttonStyle(.plain).font(.app(.footnote, .semibold)).foregroundStyle(theme.secondaryInk).frame(width: 28, height: 28).contentShape(.rect)
    }
}
