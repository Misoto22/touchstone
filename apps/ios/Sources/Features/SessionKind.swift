import MisotoComponents
import MisotoTheme
import SwiftUI

/// How a category of sessions is drawn. One that the owner made up gets a tag, always in the same colour.
struct SessionKindLook {
    var symbol: String
    var hue: Hue

    init(_ name: String) {
        if let known = Self.known[name.uppercased()] { (symbol, hue) = known } else {
            let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
            (symbol, hue) = ("tag", [Hue.blue, .green, .amber, .red][sum % 4])
        }
    }

    private static let known: [String: (String, Hue)] = [
        "BUILD": ("hammer", .blue), "SHAPE": ("ruler", .blue), "PATCH": ("bandage", .red), "TWEAK": ("gauge.with.dots.needle.67percent", .green), "SHIP": ("paperplane", .green),
        "PROBE": ("testtube.2", .amber), "WRITE": ("text.alignleft", .gray), "AUDIT": ("checklist", .amber), "STUDY": ("book", .gray),
    ]
}

/// The category of a session, as short as it is called.
struct SessionKindTag: View {
    var name: String

    var body: some View {
        let look = SessionKindLook(name)
        HStack(spacing: 4) {
            Image(systemName: look.symbol).imageScale(.small)
            Text(verbatim: name)
        }
        .font(.app(.caption, .semibold)).foregroundStyle(look.hue.words).lineLimit(1).fixedSize()
        .padding(.horizontal, 6).padding(.vertical, 2).background(look.hue.tint.ink.opacity(0.12), in: .rect(cornerRadius: 5, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

extension Talk {
    /// Its category, where somebody knows it.
    var kind: String? { category.flatMap { $0.isEmpty ? nil : $0 } }
}

/// In a menu: says what kind of work a session is, where it was taken for another.
struct SessionKindPicker: View {
    var talk: Talk
    @Binding var problem: String?
    @Environment(AppModel.self) private var app

    var body: some View {
        let kinds = app.conventions.value?.common.kinds ?? []
        if !kinds.isEmpty {
            Menu("Category", systemImage: "tag") {
                Picker("Category", selection: Binding { talk.kind ?? "" } set: { kind in Task { problem = await app.label(talk, category: kind) } }) {
                    ForEach(kinds, id: \.name) { kind in Label { Text(verbatim: kind.name) } icon: { Image(systemName: SessionKindLook(kind.name).symbol) }.tag(kind.name) }
                }
                .pickerStyle(.inline).labelsHidden()
            }
        }
    }
}

/// The categories, and whether sessions get their names by themselves.
struct SessionKindsPage: View {
    @Binding var rules: Rules
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Page(name: Text("Categories"), refresh: {}) {
            RowSection("Names") {
                Row(title: Text("Name sessions automatically"), endsInControl: true) { WorkIcon(symbol: "wand.and.sparkles", tint: (rules.named ? Hue.green : .gray).tint, size: Space.icon) } detail: { Text("A small model reads the titles. Uses a little of your subscription.") } end: {
                    Toggle(isOn: $rules.named) { Text("Name sessions automatically") }.labelsHidden().tint(theme.accent)
                } under: {}
            }
            RowSection("Categories", note: Text(rules.kinds.count, format: .number)) {
                ForEach(Array(rules.kinds.enumerated()), id: \.element.name) { at, kind in
                    let look = SessionKindLook(kind.name)
                    NavigationLink { SessionKindPage(rules: $rules, place: at, kind: kind).opensAsPage() } label: {
                        Row(title: Text(verbatim: kind.name), way: .on) { WorkIcon(symbol: look.symbol, tint: look.hue.tint, size: Space.icon) } detail: { Text(verbatim: kind.covers).lineLimit(2) } end: {} under: {}
                    }
                    .buttonStyle(Pressable())
                }
                if rules.kinds.count < 20 {
                    NavigationLink { SessionKindPage(rules: $rules, place: nil, kind: RulesKind(name: "", covers: "", also: "", duty: .dev)).opensAsPage() } label: {
                        Row(title: Text("New category"), way: .on) { WorkIcon(symbol: "plus", tint: Hue.gray.tint, size: Space.icon) } detail: {} end: {} under: {}
                    }
                    .buttonStyle(Pressable())
                }
            }
        }
        .named("Categories")
    }
}

/// One category: what it is called, and what belongs in it.
private struct SessionKindPage: View {
    @Binding var rules: Rules
    /// Nil for one that is new.
    var place: Int?
    @State var kind: RulesKind
    @Environment(\.dismiss) private var dismiss
    @Environment(\.misotoTheme) private var theme

    private var isTaken: Bool { rules.kinds.enumerated().contains { $0.offset != place && $0.element.name.caseInsensitiveCompare(kind.name) == .orderedSame } }

    var body: some View {
        Page(name: kind.name.isEmpty ? Text("New category") : Text(verbatim: kind.name), refresh: {}) {
            RowSection("Name", inset: 0) {
                field("Name", $kind.name, prompt: "PATCH")
                field("Also counts", $kind.also, prompt: "修复")
            }
            VStack(alignment: .leading, spacing: Space.title) {
                SectionTitle(title: Text("What belongs in it"))
                TextField("Something behaved wrongly and was corrected", text: $kind.covers, axis: .vertical).font(.app(.body)).foregroundStyle(theme.ink).lineLimit(3...).padding(Space.margin).card()
            }
            VStack(alignment: .leading, spacing: Space.title) {
                SectionTitle(title: Text("Side of the project"))
                Pills(selection: $kind.duty, choices: [RulesDuty.dev, .ops].map { .init(value: $0, name: Text(Duty($0).title)) }) { Image(systemName: Duty($0).symbol).font(.system(size: 13)) }
            }
            if isTaken { Sign(Text("There is one of this name already"), "exclamationmark.triangle", .amber).font(.app(.footnote)) }
            HStack(spacing: Space.gap) {
                if let place, rules.kinds.count > 1 {
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        rules.kinds.remove(at: place)
                        dismiss()
                    }
                    .buttonStyle(.quiet)
                }
                Spacer(minLength: 0)
                Button("Use", systemImage: "checkmark") {
                    kind.name = kind.name.trimmingCharacters(in: .whitespaces)
                    if let place { rules.kinds[place] = kind } else { rules.kinds.append(kind) }
                    dismiss()
                }
                .buttonStyle(.prominent).disabled(isTaken || kind.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .font(.app(.callout, .medium)).buttonBorderShape(.capsule)
        }
        .named(kind.name.isEmpty ? Text("New category") : Text(verbatim: kind.name))
    }

    private func field(_ title: LocalizedStringResource, _ text: Binding<String>, prompt: String) -> some View {
        HStack {
            Text(title).foregroundStyle(theme.secondaryInk)
            TextField(text: text, prompt: Text(verbatim: prompt)) { Text(title) }.multilineTextAlignment(.trailing).autocorrectionDisabled()
                .onChange(of: text.wrappedValue) { if text.wrappedValue.count > 20 { text.wrappedValue = String(text.wrappedValue.prefix(20)) } }
        }
        .font(.app(.callout)).padding(.horizontal, Space.margin).frame(minHeight: Ground.plain)
    }
}
