import MisotoMotion
import MisotoTheme
import SwiftUI

/// One file: what it is called, how much of it is different, and, unfolded, each line.
struct ChangedFile: View {
    var file: ChangesFile
    var review: Review
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let isOpen = review.open.contains(file.path), url = URL(filePath: file.path), folder = file.path.dropLast(url.lastPathComponent.count)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Moves.room) { if isOpen { review.open.remove(file.path) } else { review.open.insert(file.path) } }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right").font(.app(.caption2, .semibold)).foregroundStyle(theme.colors.tertiaryInk).rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 12)
                    FileIcon(path: file.path, size: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: url.lastPathComponent).font(.app(.subheadline, .medium)).foregroundStyle(theme.ink).strikethrough(file.status == .gone)
                        if !folder.isEmpty || !file.old.isEmpty { Text(verbatim: file.old.isEmpty ? String(folder) : "\(file.old) →").font(.app(.caption)).foregroundStyle(theme.secondaryInk).truncationMode(.head) }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 8)
                    if review.count(of: file.path) > 0 { Image(systemName: "text.bubble").foregroundStyle(theme.accent) }
                    if let word = file.status.word { Text(word.name).font(.app(.caption, .medium)).foregroundStyle(word.hue.words) }
                    Counted(added: file.added, removed: file.removed)
                }
                .font(.app(.footnote, .medium)).padding(.horizontal, 14).frame(minHeight: 48).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityValue(isOpen ? Text("Open") : Text("Folded"))
            .overlay(alignment: .leading) { if file.status != .gone { OpensFile(path: file.path).frame(width: 40, height: 48).padding(.leading, 30) } }
            if isOpen { lines.transition(.opacity) }
        }
        .card()
    }

    @ViewBuilder
    private var lines: some View {
        theme.hairline.frame(height: 1)
        if file.pieces.isEmpty { aside(file.isBinary ? "Not shown as text" : "Nothing in it is different") }
        DiffLines(file: file, review: review)
        if file.isCut { aside("The rest is too long to show here") }
    }

    private func aside(_ words: LocalizedStringResource) -> some View {
        Text(words).font(.app(.footnote)).foregroundStyle(theme.secondaryInk).frame(maxWidth: .infinity, minHeight: 44)
    }
}

extension ChangesStatus {
    /// Nothing where it is only different.
    fileprivate var word: (name: LocalizedStringResource, hue: Hue)? {
        switch self {
        case .new: ("New file", .green)
        case .gone: ("Deleted", .red)
        case .moved: ("Moved", .blue)
        case .changed: nil
        }
    }
}

/// A line, what was noted on it, and the place to write that.
struct ChangedLine: View {
    var line: ChangesLine
    /// With the colours of its language, as soon as they are known.
    var text: AttributedString?
    var path: String
    var review: Review
    @State private var isWriting = false
    @State private var isPointedAt = false
    @State private var note = ""
    @FocusState private var isFocused: Bool
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let noted = review.note(on: line, of: path)
        VStack(alignment: .leading, spacing: 0) {
            Button { write(noted) } label: { DiffLine(line: line, text: text, isPointedAt: isPointedAt) }.buttonStyle(Bare()).onHover { isPointedAt = $0 }
                .accessibilityLabel(Text(verbatim: line.text)).accessibilityHint(Text("Write a note"))
            if isWriting { field.transition(.opacity) } else if let noted {
                Button { write(noted) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "text.bubble").foregroundStyle(theme.accent)
                        Text(verbatim: noted).foregroundStyle(theme.ink).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .font(.app(.subheadline)).padding(10).background(theme.accent.opacity(0.1), in: .rect(cornerRadius: 10, style: .continuous)).contentShape(.rect)
                }
                .buttonStyle(.plain).padding(.horizontal, 12).padding(.vertical, 6).transition(.opacity)
            }
        }
    }

    private var field: some View {
        VStack(alignment: .trailing, spacing: 8) {
            TextField("What should be different here?", text: $note, axis: .vertical).textFieldStyle(.plain).font(.app(.subheadline)).lineLimit(2...8).focused($isFocused).accessibilityIdentifier("note")
            HStack(spacing: 8) {
                Button("Cancel") { close() }.buttonStyle(.quiet)
                Button("Save") {
                    review.write(note, on: line, of: path)
                    close()
                }
                .buttonStyle(.prominent)
            }
            .font(.app(.footnote, .semibold))
        }
        .padding(12).floats(in: .rect(cornerRadius: 12, style: .continuous)).padding(.horizontal, 12).padding(.vertical, 8)
        .onAppear { isFocused = true }
    }

    private func write(_ noted: String?) {
        note = noted ?? ""
        withAnimation(Moves.room) { isWriting = true }
    }

    private func close() { withAnimation(Moves.room) { isWriting = false } }
}

/// Nothing but its words: lines of a file are to lie on each other without a gap or a corner.
private struct Bare: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.6 : 1) }
}
