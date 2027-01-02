import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// What belongs together, one setting below the other with a thin line between them.
struct SettingGroup<Rows: View>: View {
    var title: LocalizedStringResource
    var note: Text?
    @ViewBuilder var rows: Rows
    @Environment(\.misotoTheme) private var theme

    init(_ title: LocalizedStringResource, note: Text? = nil, @ViewBuilder rows: () -> Rows) { (self.title, self.note, self.rows) = (title, note, rows()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                note?.font(.system(size: 12)).foregroundStyle(theme.secondaryInk)
            }
            .frame(minHeight: 28)
            SettingLines { rows }
        }
    }
}

struct SettingLines<Rows: View>: View {
    @ViewBuilder var rows: Rows
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Group(subviews: rows) { all in
            VStack(spacing: 0) {
                ForEach(all) { row in
                    if row.id != all.first?.id { Rectangle().fill(theme.hairline).frame(height: 1) }
                    row
                }
            }
        }
    }
}

/// One setting: a quiet sign, what it is, and at the end what it is set with.
struct SettingRow<Mark: View, Detail: View, End: View, Under: View>: View {
    var title: Text
    @ViewBuilder var mark: Mark
    @ViewBuilder var detail: Detail
    @ViewBuilder var end: End
    @ViewBuilder var under: Under
    @Environment(\.misotoTheme) private var theme
    static var words: CGFloat { 32 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                mark.frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 2) {
                    title.font(.app(.subheadline)).foregroundStyle(theme.ink).lineLimit(2)
                    detail.font(.system(size: 12)).foregroundStyle(theme.secondaryInk).lineLimit(3)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 16)
                end.font(.system(size: 13)).foregroundStyle(theme.ink)
            }
            .frame(minHeight: 28)
            Group(subviews: under) { all in if !all.isEmpty { VStack(alignment: .leading, spacing: 8) { all }.padding(.leading, Self.words) } }
        }
        .padding(.vertical, 9)
    }
}

/// The sign of a setting. None of them is louder than another.
struct SettingSign: View {
    var symbol: String
    @Environment(\.misotoTheme) private var theme
    init(_ symbol: String) { self.symbol = symbol }
    var body: some View { Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(theme.secondaryInk).accessibilityHidden(true) }
}

extension View {
    /// What can be written in or changed looks like it.
    func settable(isOn: Bool = false) -> some View { modifier(Settable(isOn: isOn)) }
}

private struct Settable: ViewModifier {
    var isOn: Bool
    @State private var isOver = false
    @Environment(\.misotoTheme) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        content.frame(height: 28).background(theme.ink.opacity(isOver || isOn ? 0.07 : 0.045), in: shape)
            .overlay { shape.strokeBorder(theme.ink.opacity(isOn ? 0.35 : 0), lineWidth: 1) }
            .onHover { isOver = $0 }.animation(Moves.pointer(isOver), value: isOver).animation(Moves.light, value: isOn)
    }
}

/// A few choices beside each other on one plate, the chosen one raised. Where there is no room for them, a menu.
struct Options<Value: Hashable>: View {
    var title: LocalizedStringResource
    var choices: [(value: Value, name: LocalizedStringResource)]
    @Binding var selection: Value
    @Namespace private var space
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                ForEach(choices, id: \.value) { choice in
                    let isOn = choice.value == selection
                    Button { withAnimation(Moves.choice) { selection = choice.value } } label: {
                        Text(choice.name).font(.system(size: 12.5, weight: isOn ? .medium : .regular)).foregroundStyle(isOn ? theme.ink : theme.secondaryInk).lineLimit(1).fixedSize()
                            .padding(.horizontal, 10).frame(height: 24)
                            .background { if isOn { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(ColorPair(light: 0xFFFFFF, dark: 0x454543))).shadow(color: .black.opacity(0.12), radius: 1.5, y: 0.5).matchedGeometryEffect(id: "on", in: space) } }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(2).background(theme.ink.opacity(0.06), in: .rect(cornerRadius: 8, style: .continuous))
            OneOf(title, chosen: selection, of: choices.map(\.value)) { selection = $0 } name: { value in choices.first { $0.value == value }.map { Text($0.name) } ?? Text(verbatim: "") }
        }
    }
}

/// A setting whose choices stand under its name.
struct Choosing<Value: Hashable>: View {
    var title: LocalizedStringResource
    var symbol: String
    var hue: Hue
    var choices: [(value: Value, name: LocalizedStringResource)]
    @Binding var selection: Value

    var body: some View {
        SettingRow(title: Text(title)) { SettingSign(symbol) } detail: {} end: { Options(title: title, choices: choices, selection: $selection) } under: {}
    }
}

/// A setting that is on or off.
struct Switching: View {
    var title: LocalizedStringResource
    var detail: LocalizedStringResource?
    var symbol: String
    var hue: Hue
    /// A mark of its own, where it is about a product.
    var tech: String?
    @Binding var isOn: Bool
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        SettingRow(title: Text(title)) {
            if let tech { TechIcon(name: tech, symbol: symbol, size: 20) } else { SettingSign(symbol) }
        } detail: { if let detail { Text(detail) } } end: { Toggle(isOn: $isOn) { Text(title) }.labelsHidden() } under: {}
    }
}

/// Words that are kept with Return, or when one goes elsewhere.
struct Writing: View {
    var title: LocalizedStringResource
    var symbol: String
    var hue: Hue
    var prompt = ""
    var text: String
    var width: CGFloat = 240
    var save: (String) -> Void
    @State private var draft = ""
    @FocusState private var isWriting: Bool

    var body: some View {
        SettingRow(title: Text(title)) { SettingSign(symbol) } detail: {} end: {
            TextField(text: $draft, prompt: Text(verbatim: prompt)) { Text(title) }
                .textFieldStyle(.plain).font(.system(size: 13)).autocorrectionDisabled().focused($isWriting).onSubmit(keep)
                .padding(.horizontal, 9).frame(width: width).settable(isOn: isWriting)
        } under: {}
        .onAppear { draft = text }
        .onChange(of: text) { if !isWriting { draft = text } }
        .onChange(of: isWriting) { if !isWriting { keep() } }
    }

    private func keep() {
        let words = draft.trimmingCharacters(in: .whitespaces)
        if words != text { save(words) }
    }
}

/// Several of a kind: each can go, and one more can come.
struct Listing: View {
    var title: LocalizedStringResource
    var symbol: String
    var hue: Hue
    var prompt: String
    var items: [String]
    /// The last one has to stay.
    var needsOne = false
    /// Picked in a window of the system, where it is a folder.
    var isFolders = false
    var save: ([String]) -> Void
    @State private var draft = ""
    @State private var picks = false
    @State private var adds = false
    @FocusState private var isWriting: Bool
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        SettingRow(title: Text(title)) { SettingSign(symbol) } detail: {} end: {
            if adds {
                TextField(text: $draft, prompt: Text(verbatim: prompt)) { Text("Add…") }
                    .textFieldStyle(.plain).font(.system(size: 13)).autocorrectionDisabled().focused($isWriting).onSubmit { add(draft) }.onExitCommand { adds = false }
                    .padding(.horizontal, 9).frame(width: 240).settable(isOn: isWriting)
                    .onAppear { isWriting = true }.onChange(of: isWriting) { if !isWriting { add(draft) } }
            } else { Button("Add", systemImage: "plus") { if isFolders { picks = true } else { adds = true } }.buttonStyle(.quiet).font(.system(size: 12)) }
        } under: {
            if !items.isEmpty {
                FlowLine(spacing: 6) {
                    ForEach(items, id: \.self) { item in
                        HStack(spacing: 6) {
                            Text(verbatim: item).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                            if !needsOne || items.count > 1 {
                                Button("Remove \(item)", systemImage: "xmark") { save(items.filter { $0 != item }) }
                                    .labelStyle(.iconOnly).font(.system(size: 8, weight: .semibold)).buttonStyle(.plain).foregroundStyle(theme.secondaryInk)
                            }
                        }
                        .font(.system(size: 12)).foregroundStyle(theme.ink).padding(.horizontal, 8).frame(height: 24).background(theme.ink.opacity(0.06), in: .rect(cornerRadius: 6, style: .continuous))
                    }
                }
            }
        }
        .animation(Moves.room, value: items)
        .fileImporter(isPresented: $picks, allowedContentTypes: [.folder]) { found in
            if let url = try? found.get() { add(url.path.replacing(URL.homeDirectory.path, with: "~", maxReplacements: 1)) }
        }
    }

    private func add(_ text: String) {
        let word = text.trimmingCharacters(in: .whitespaces)
        (draft, adds) = ("", false)
        if !word.isEmpty, !items.contains(word) { save(items + [word]) }
    }
}

/// How many, by steps.
struct Counting: View {
    var title: LocalizedStringResource
    var symbol: String
    var hue: Hue
    var value: Double
    var range: ClosedRange<Double>
    var step: Double = 1
    var format: (Double) -> String = { $0.formatted() }
    var save: (Double) -> Void

    var body: some View {
        SettingRow(title: Text(title)) { SettingSign(symbol) } detail: {} end: {
            HStack(spacing: 0) {
                turn("minus", -1)
                Text(verbatim: format(value)).font(.system(size: 13, weight: .medium)).monospacedDigit().contentTransition(.numericText(value: value)).lineLimit(1).fixedSize().frame(minWidth: 30)
                turn("plus", 1)
            }
            .settable()
            .accessibilityElement().accessibilityLabel(Text(title)).accessibilityValue(Text(verbatim: format(value))).accessibilityAdjustableAction { change($0 == .increment ? 1 : -1) }
        } under: {}
    }

    private func turn(_ symbol: String, _ by: Double) -> some View {
        Button { change(by) } label: { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).frame(width: 28, height: 28).contentShape(.rect) }
            .buttonStyle(.plain).buttonRepeatBehavior(.enabled).disabled(!range.contains(value + by * step))
    }

    private func change(_ by: Double) {
        let next = min(max(value + by * step, range.lowerBound), range.upperBound)
        if next != value { withAnimation(Moves.choice) { save(next) } }
    }
}

/// A small button at the end of a row, which waits for its answer.
struct Doing: View {
    var title: LocalizedStringResource
    var symbol: String
    var role: ButtonRole?
    var question: LocalizedStringResource?
    var action: () async throws -> Void

    var body: some View { Act(title, symbol: symbol, role: role, question: question, action: action).buttonStyle(.quiet).controlSize(.regular).font(.system(size: 12)) }
}

/// One of a few, from a menu that shows what is chosen.
struct OneOf<Value: Hashable>: View {
    var title: LocalizedStringResource
    var chosen: Value
    var values: [Value]
    var choose: (Value) -> Void
    var name: (Value) -> Text
    @Environment(\.misotoTheme) private var theme

    init(_ title: LocalizedStringResource, chosen: Value, of values: [Value], choose: @escaping (Value) -> Void, name: @escaping (Value) -> Text) {
        (self.title, self.chosen, self.values, self.choose, self.name) = (title, chosen, values, choose, name)
    }

    var body: some View {
        Menu {
            Picker(selection: Binding { chosen } set: { choose($0) }) { ForEach(values, id: \.self) { name($0).tag($0) } } label: { Text(title) }.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 5) {
                name(chosen).font(.system(size: 13)).foregroundStyle(theme.ink)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .medium)).foregroundStyle(theme.secondaryInk)
            }
            .padding(.horizontal, 9).settable().contentShape(.rect)
        }
        .accessibilityLabel(Text(title)).accessibilityValue(name(chosen))
    }
}
