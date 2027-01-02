import MisotoTheme
import SwiftUI

/// What its owner wrote, and what somebody else did to the same file meanwhile: the lines in which both differ, beside each other or, on
/// a narrow page, below each other.
struct TwoVersions: View {
    var own: String
    var other: String
    @State private var sides: Sides?
    @Environment(\.misotoTheme) private var theme

    private struct Sides: Sendable { var start: Int, own: [String], other: [String] }

    var body: some View {
        ScrollView {
            if let sides {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: Space.gap) { both(sides) }.frame(minWidth: 620)
                    VStack(alignment: .leading, spacing: Space.section) { both(sides) }
                }
                .padding(Space.margin)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: [own, other]) { sides = await Self.cut(own, other) }
    }

    @ViewBuilder
    private func both(_ sides: Sides) -> some View {
        side("Yours", "pencil", sides.own, from: sides.start, .blue)
        side("On the machine", "desktopcomputer", sides.other, from: sides.start, .amber)
    }

    private func side(_ name: LocalizedStringKey, _ symbol: String, _ lines: [String], from start: Int, _ hue: Hue) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(name, systemImage: symbol).labelIconToTitleSpacing(6).font(.app(.footnote, .semibold)).foregroundStyle(hue.words)
            LazyVStack(alignment: .leading, spacing: 0) {
                if lines.isEmpty { Text("These lines are not there").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).padding(12) }
                ForEach(lines.indices, id: \.self) { at in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(verbatim: String(start + at + 1)).foregroundStyle(theme.colors.tertiaryInk).frame(width: 36, alignment: .trailing)
                        Text(verbatim: lines[at].isEmpty ? " " : lines[at]).foregroundStyle(theme.ink).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.code(.caption)).padding(.vertical, 2)
                }
            }
            .padding(.vertical, 6).textSelection(.enabled).background(hue.tint.soft.opacity(0.35), in: .rect(cornerRadius: 10, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @concurrent private static func cut(_ own: String, _ other: String) async -> Sides {
        let gap = filesDiffer(one: own, other: other)
        func lines(_ text: String, to end: Int) -> [String] { text.split(separator: "\n", omittingEmptySubsequences: false).dropFirst(gap.start).prefix(max(end - gap.start, 0)).map(String.init) }
        return Sides(start: gap.start, own: lines(own, to: gap.oneEnd), other: lines(other, to: gap.otherEnd))
    }
}
