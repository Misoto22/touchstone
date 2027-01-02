import MisotoTheme
import SwiftUI

/// A table that was written as text.
struct TableFace: View {
    var words: String
    var isTabbed: Bool
    /// Not all of it came, or there is nothing to make a table of.
    @State private var table: FileTable?
    @State private var columns: [TableColumn] = []
    @State private var widths: [CGFloat] = []
    @Environment(\.misotoTheme) private var theme

    private static let height: CGFloat = Ground.isTable ? 28 : 36, number: CGFloat = 56

    var body: some View {
        Group {
            if let table {
                let count = table.count()
                LongList(count: count, height: Self.height, width: widths.reduce(Self.number, +)) { head } line: { at in TableLine(table: table, at: at, widths: widths, columns: columns, number: Self.number).equatable() }
            } else { Color.clear }
        }
        .task(id: words) {
            guard let made = await Self.made(words, isTabbed) else { return }
            (columns, widths) = (made.columns(), made.columns().map { min(max(CGFloat(max($0.width, 3)) * (Ground.isTable ? 7.4 : 9) + 28, 64), 340) })
            table = made
        }
    }

    private var head: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: Self.number)
            ForEach(columns.indices, id: \.self) { at in
                Text(verbatim: columns[at].name).lineLimit(1).padding(.horizontal, 12).frame(width: widths[at], alignment: columns[at].isNumber ? .trailing : .leading)
            }
        }
        .font(.app(.footnote, .semibold)).foregroundStyle(theme.ink).frame(height: Self.height + 4, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
        .background(Ground.paper).overlay(alignment: .bottom) { theme.hairline.frame(height: 1) }
    }

    @concurrent private static func made(_ words: String, _ isTabbed: Bool) async -> FileTable? { Task.isCancelled ? nil : FileTable(text: words, isTabbed: isTabbed) }
}

private struct TableLine: View, Equatable {
    var table: FileTable
    var at: Int
    var widths: [CGFloat]
    var columns: [TableColumn]
    var number: CGFloat
    @Environment(\.misotoTheme) private var theme

    /// The same line of the same table. It is asked with each step of the scrolling.
    nonisolated static func == (one: Self, other: Self) -> Bool { one.at == other.at && one.table === other.table }

    var body: some View {
        let cells = table.rows(start: at, count: 1).first ?? []
        HStack(spacing: 0) {
            Text(at + 1, format: .number.grouping(.never)).font(.app(.caption)).monospacedDigit().foregroundStyle(theme.colors.tertiaryInk).padding(.trailing, 10).frame(width: number, alignment: .trailing)
            ForEach(columns.indices, id: \.self) { column in
                Text(verbatim: cells.indices.contains(column) ? cells[column] : "").monospacedDigit().lineLimit(1).padding(.horizontal, 12).frame(width: widths[column], alignment: columns[column].isNumber ? .trailing : .leading)
            }
        }
        .font(.app(.footnote)).foregroundStyle(theme.ink).frame(maxHeight: .infinity).overlay(alignment: .bottom) { theme.hairline.frame(height: 1).opacity(0.6) }
    }
}

/// JSON, value by value. What is long is folded.
struct DataFace: View {
    var words: String
    @State private var tree: DataTree?
    @State private var isOther = false
    /// Goes up when something was folded, since the tree does not say so itself.
    @State private var turns = 0
    @State private var count = 0
    @Environment(\.misotoTheme) private var theme

    private static let height: CGFloat = Ground.isTable ? 24 : 34

    var body: some View {
        Group {
            if let tree {
                LongList(count: count, height: Self.height) { EmptyView() } line: { at in
                    if let line = tree.lines(start: at, count: 1).first { DataRow(line: line) { turn(tree, line.id) } }
                }
                .id(ObjectIdentifier(tree)).padding(.top, 8)
                .overlay(alignment: .bottomTrailing) { folding(tree) }
            } else if isOther {
                EmptyScene("This is no plain JSON", systemImage: "curlybraces", description: Text("It may have remarks in it, or end too early. The source shows all of it.")).frame(maxHeight: .infinity)
            } else { Color.clear }
        }
        .task(id: words) {
            let made = await Self.made(words)
            guard !Task.isCancelled else { return }
            (tree, isOther, count) = (made, made == nil, made?.count() ?? 0)
        }
    }

    private func turn(_ tree: DataTree, _ id: Int) {
        tree.turn(id: id)
        (count, turns) = (tree.count(), turns + 1)
    }

    private func folding(_ tree: DataTree) -> some View {
        HStack(spacing: 0) {
            sign("Open all", "arrow.up.and.line.horizontal.and.arrow.down") { tree.turnAll(isOpen: true) }
            sign("Fold all", "arrow.down.and.line.horizontal.and.arrow.up") { tree.turnAll(isOpen: false) }
        }
        .padding(.horizontal, 4).floats(in: .capsule).padding(12)
    }

    private func sign(_ name: LocalizedStringKey, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(name, systemImage: symbol) {
            action()
            (count, turns) = (tree?.count() ?? 0, turns + 1)
        }
        .labelStyle(.iconOnly).buttonStyle(.plain).font(.app(.footnote, .medium)).foregroundStyle(theme.secondaryInk).frame(width: 34, height: 32).contentShape(.rect).help(Text(name))
    }

    @concurrent private static func made(_ words: String) async -> DataTree? { try? DataTree.read(text: words) }
}

private struct DataRow: View {
    var line: DataLine
    var turn: () -> Void
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let folds = line.count > 0
        HStack(spacing: 6) {
            Image(systemName: "chevron.right").font(.app(.caption2, .semibold)).foregroundStyle(theme.colors.tertiaryInk).rotationEffect(.degrees(line.isOpen ? 90 : 0)).opacity(folds ? 1 : 0).frame(width: 12)
            if !line.key.isEmpty { Text(verbatim: line.key).foregroundStyle(line.isPlace ? theme.colors.tertiaryInk : CodeInk.colour(.key) ?? theme.ink).fixedSize() }
            value
            Spacer(minLength: 0)
        }
        .font(.code(.footnote)).lineLimit(1).padding(.leading, CGFloat(line.depth) * 16 + Space.margin).padding(.trailing, Space.margin).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(.rect)
        .onTapGesture { if folds { turn() } }.accessibilityElement(children: .combine).accessibilityAddTraits(folds ? .isButton : [])
    }

    @ViewBuilder
    private var value: some View {
        switch line.kind {
        case .object: Text(verbatim: line.count == 0 ? "{}" : line.isOpen ? "{" : "{ \(line.count) }").foregroundStyle(theme.secondaryInk)
        case .list: Text(verbatim: line.count == 0 ? "[]" : line.isOpen ? "[" : "[ \(line.count) ]").foregroundStyle(theme.secondaryInk)
        case .text: Text(verbatim: "\"\(line.value.prefix(2_000))\"").foregroundStyle(CodeInk.colour(.text) ?? theme.ink)
        case .number: Text(verbatim: line.value).foregroundStyle(CodeInk.colour(.number) ?? theme.ink)
        case .word: Text(verbatim: line.value).foregroundStyle(CodeInk.colour(.keyword) ?? theme.ink)
        }
    }
}
