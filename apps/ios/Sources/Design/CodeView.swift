import MisotoTheme
import SwiftUI

/// Code in an answer: what it is written in, a button that takes it along, and its lines.
struct CodeView: View {
    var language: String
    var blocks: [ProsePiece.Block]
    /// Of the longest line.
    var letters: Int
    var found: Found?
    /// All of it, as it was written.
    var source: () -> String
    @State private var isPointedAt = false
    @State private var pointing: Task<Void, Never>?
    /// Of one line, as soon as some of them stand.
    @State private var line: CGFloat = 17
    @Environment(\.proseWidth) private var width
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            head
            // Most of it is not wider than the page, and something that scrolls takes long to make.
            if CGFloat(letters) * Font.codeWidth(.footnote) + Space.gap * 2 <= width { lines.frame(maxWidth: .infinity, alignment: .leading) } else { ScrollView(.horizontal) { lines }.scrollIndicators(.hidden) }
        }
        .background(theme.ink.opacity(0.04), in: .rect(cornerRadius: 12, style: .continuous))
        .onHover { point($0) }
    }

    /// What only goes by under the pointer is not pointed at.
    private func point(_ isNow: Bool) {
        pointing?.cancel()
        guard isNow else { if isPointedAt { withAnimation(Moves.pointer(false)) { isPointedAt = false } }; return }
        pointing = Task {
            guard (try? await Task.sleep(for: .milliseconds(90))) != nil else { return }
            withAnimation(Moves.pointer(true)) { isPointedAt = true }
        }
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { place, block in
                CodeLines(block: block, found: found?.within(text: place), line: $line, isShort: blocks.count < 3).equatable()
                    .marks(found?.spot?.text == place)
            }
        }
        .font(.code(.footnote)).lineSpacing(3).padding(.horizontal, Space.gap).padding(.bottom, Space.gap)
    }

    private var head: some View {
        HStack(spacing: 6) {
            if let tech = Tech(CodeInk.name(language)) { TechMark(tech: tech, size: 12).saturation(0.8) } else { Image(systemName: codeLanguage(name: language) == .shell ? "terminal" : "chevron.left.forwardslash.chevron.right").imageScale(.small) }
            if !language.isEmpty { Text(verbatim: CodeInk.name(language)) }
            Spacer(minLength: 8)
            if isPointedAt || !Ground.hasPointer { CopyButton(text: source).transition(.opacity) }
        }
        .accessibilityElement(children: .combine).accessibilityAction(named: Text("Copy")) { Clipboard.put(source()) }
        .font(.app(.caption)).foregroundStyle(theme.secondaryInk).padding(.leading, Space.gap).padding(.trailing, 4).frame(height: 34)
    }
}

extension EnvironmentValues {
    /// How wide an answer may be. 0: nobody knows.
    @Entry var proseWidth: CGFloat = 0
}

/// Some lines of it. Where there are many, those far from what is seen only keep their place.
private struct CodeLines: View, Equatable {
    var block: ProsePiece.Block
    var found: Found?
    @Binding var line: CGFloat
    var isShort: Bool
    @State private var isNear = false

    nonisolated static func == (one: Self, other: Self) -> Bool { one.isShort == other.isShort && one.found == other.found && one.block == other.block }

    var body: some View {
        Group {
            if isShort || isNear {
                Text(found?.marked(block.text, at: 0) ?? block.text).fixedSize()
                    // The space between two lines is not below the last one.
                    .padding(.bottom, 3)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { line = $0 / CGFloat(block.lines) }
            } else { Color.clear.frame(width: 1, height: line * CGFloat(block.lines)) }
        }
        .onGeometryChange(for: Bool.self) { place in
            guard !isShort, let seen = place.bounds(of: .scrollView(axis: .vertical)) else { return true }
            return seen.insetBy(dx: -.greatestFiniteMagnitude / 4, dy: -seen.height).intersects(CGRect(origin: .zero, size: place.size))
        } action: { isNear = $0 }
    }
}

/// Takes something along, and says for a moment that it did.
struct CopyButton: View {
    var text: () -> String
    @State private var copies = 0
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Button("Copy", systemImage: copies > 0 ? "checkmark" : "square.on.square") {
            Clipboard.put(text())
            withAnimation(Moves.choice) { copies += 1 }
        }
        .labelStyle(.iconOnly).font(.app(.caption)).foregroundStyle(copies > 0 ? Hue.green.words : theme.secondaryInk).contentTransition(.symbolEffect(.replace)).buttonStyle(.plain)
        .frame(width: 32, height: 32).contentShape(.rect).sensoryFeedback(.success, trigger: copies) { $1 > $0 }
        .task(id: copies) {
            guard copies > 0, (try? await Task.sleep(for: .seconds(1.6))) != nil else { return }
            withAnimation(Moves.room) { copies = 0 }
        }
    }
}
