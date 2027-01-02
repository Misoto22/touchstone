import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// A list that shows its first rows, the most important ones, and leads to a page with all of them. Nothing where it is empty.
struct ShortSection<Item: Identifiable, Line: View>: View {
    var title: LocalizedStringResource
    /// How many there are, where that is not the number of rows.
    var count: Int?
    var items: [Item]
    var most: Int
    var inset: CGFloat
    /// What can be looked for in a row, on the page with all of them.
    var texts: ((Item) -> [String])?
    @ViewBuilder var line: (Item) -> Line
    @State private var showsAll = false

    init(
        _ title: LocalizedStringResource, count: Int? = nil, items: [Item], most: Int = 3, inset: CGFloat = Space.words, texts: ((Item) -> [String])? = nil,
        @ViewBuilder line: @escaping (Item) -> Line
    ) {
        (self.title, self.count, self.items, self.most, self.inset, self.texts, self.line) = (title, count, items, most, inset, texts, line)
    }

    var body: some View {
        if !items.isEmpty {
            // A line that leads to one more row is no shorter than the row.
            let isShort = items.count <= most + 1
            RowSection(title, note: count == nil && isShort && Ground.saysOnlyMore ? nil : Text(count ?? items.count, format: .number), inset: inset) {
                ForEach(isShort ? items : Array(items.prefix(most))) { line($0) }
                if !isShort { ToAll(count: items.count) { showsAll = true } }
            }
            .navigationDestination(isPresented: $showsAll) { AllOfThem(title: title, items: items, inset: inset, texts: texts, line: line).opensAsPage() }
        }
    }
}

/// The last line of a list that goes on, on a page of its own.
struct ToAll: View {
    var count: Int
    var open: () -> Void

    var body: some View { Button(action: open) { AllLine(count: count) }.buttonStyle(Pressable()) }
}

/// What that line says.
struct AllLine: View {
    var count: Int
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack {
            Text("Show all \(count)").font(.app(.subheadline, .semibold)).foregroundStyle(theme.accent)
            Spacer()
            Chevron()
        }
        .padding(.horizontal, Space.margin).frame(minHeight: Ground.plain).contentShape(.rect)
    }
}

/// Every row of a list, and a way to look for one where there are many.
struct AllOfThem<Item: Identifiable, Line: View>: View {
    var title: LocalizedStringResource
    var items: [Item]
    var inset: CGFloat
    var texts: ((Item) -> [String])?
    @ViewBuilder var line: (Item) -> Line
    @State private var words = ""

    var body: some View {
        if let texts, items.count > 8 { page(items.filter { texts($0).match(words) }).looksFor($words) } else { page(items) }
    }

    private func page(_ shown: [Item]) -> some View {
        Page(refresh: {}) {
            if shown.isEmpty { ContentUnavailableView.search(text: words) } else {
                RowSection(title, note: Text(shown.count, format: .number), inset: inset) { ForEach(shown) { line($0) } }
            }
        }
        .named(Text(title))
    }
}

extension [String] {
    /// Every word is in one of them.
    func match(_ words: String) -> Bool { words.split(separator: " ").allSatisfy { word in contains { $0.localizedStandardContains(word) } } }
}

/// A list that is open or folded up. Folded, it is one line that says how many there are.
struct Fold<Item: Identifiable, Hint: View, Line: View>: View {
    var title: LocalizedStringResource
    var items: [Item]
    var inset: CGFloat = Space.words
    /// More than that are on a page of their own.
    var most = 8
    var texts: ((Item) -> [String])?
    @State var isOpen = false
    @State private var showsAll = false
    /// What is in it, in a few small pictures, while it is folded.
    @ViewBuilder var hint: Hint
    @ViewBuilder var line: (Item) -> Line
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        if !items.isEmpty {
            VStack(spacing: 0) {
                Button { withAnimation(Moves.room) { isOpen.toggle() } } label: {
                    HStack(spacing: 10) {
                        Text(title).font(.app(.callout, .semibold)).foregroundStyle(theme.ink)
                        Spacer(minLength: 8)
                        if !isOpen { hint.transition(.opacity) }
                        Text(items.count, format: .number).font(.app(.subheadline).monospacedDigit()).foregroundStyle(theme.secondaryInk)
                        Image(systemName: "chevron.down").font(.app(.caption, .semibold)).foregroundStyle(theme.colors.tertiaryInk).rotationEffect(.degrees(isOpen ? 180 : 0)).frame(width: 12)
                    }
                    .padding(.horizontal, Space.margin).frame(minHeight: Ground.plain).contentShape(.rect)
                }
                .buttonStyle(Pressable()).accessibilityAddTraits(.isHeader).accessibilityValue(isOpen ? Text("Open") : Text("Folded"))
                if isOpen {
                    let isShort = items.count <= most + 1
                    ForEach(isShort ? items : Array(items.prefix(most))) { item in
                        Between(inset: item.id == items.first?.id ? 0 : inset)
                        line(item)
                    }
                    if !isShort {
                        Between(inset: 0)
                        ToAll(count: items.count) { showsAll = true }
                    }
                }
            }
            .rows()
            .navigationDestination(isPresented: $showsAll) { AllOfThem(title: title, items: items, inset: inset, texts: texts, line: line).opensAsPage() }
        }
    }
}
