import MisotoMotion
import MisotoTheme
import SwiftUI

/// Long texts that were put in, each as a small sheet of paper with its first lines on it. They go along as text.
struct PastedStrip: View {
    var wording: Wording
    @State private var open: Wording.Pasted?

    var body: some View {
        if !wording.pasted.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(wording.pasted) { each in
                        Button { open = each } label: { PastedTile(text: each.text) }.buttonStyle(.plain)
                            .overlay(alignment: .topTrailing) { RemoveMark { wording.remove(each.id) } }
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
            }
            .scrollIndicators(.hidden).transition(.opacity)
            .sheet(item: $open) { PastedPage(text: $0.text).asSheet() }
        }
    }
}

private struct PastedTile: View {
    var text: String
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: String(text.prefix(160)).trimmingCharacters(in: .whitespacesAndNewlines)).font(.system(size: 8, design: .monospaced)).foregroundStyle(theme.secondaryInk).lineLimit(4).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Text("\(text.count) characters").font(.app(.caption2, .medium, most: 1.3)).foregroundStyle(theme.ink).lineLimit(1)
        }
        .padding(8).frame(width: 120, height: 76).background(theme.ink.opacity(0.06)).clipShape(.rect(cornerRadius: 14, style: .continuous)).contentShape(.rect)
        .accessibilityElement().accessibilityLabel(Text("Pasted text, \(text.count) characters"))
    }
}

private struct PastedPage: View {
    /// By lines, because one text of that length is slow to lay out.
    private let lines: [String]
    @Environment(\.misotoTheme) private var theme

    init(text: String) { lines = text.components(separatedBy: .newlines) }

    var body: some View {
        NavigationStack {
            SheetPage(Text("Pasted text"), leaves: .close) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(lines.indices, id: \.self) { Text(verbatim: lines[$0].isEmpty ? " " : lines[$0]).font(.code(.footnote)).foregroundStyle(theme.ink).frame(maxWidth: .infinity, alignment: .leading) }
                }
                .textSelection(.enabled)
            }
        }
    }
}

/// The small cross at the corner of something that would go along.
struct RemoveMark: View {
    var remove: () -> Void
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Button("Remove", systemImage: "xmark", action: remove)
            .labelStyle(.iconOnly).font(.system(size: 10, weight: .bold)).foregroundStyle(theme.paper)
            .frame(width: 22, height: 22).background(theme.ink, in: .circle).padding(5).contentShape(.rect).buttonStyle(.plain)
    }
}
