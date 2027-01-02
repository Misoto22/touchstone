import MisotoComponents
import MisotoTheme
import SwiftUI

/// The mark of a provider that is set up with a key or a program.
enum SetupLook {
    static func symbol(_ id: String) -> String {
        switch id {
        case "fal": "bolt"
        case "litellm": "arrow.triangle.branch"
        case "antigravity": "paperplane"
        default: "cpu"
        }
    }
}

extension Setup {
    /// How it stands.
    var sign: Sign {
        if !problem.isEmpty { return Sign(Text(verbatim: problem), "exclamationmark.triangle", .amber) }
        if isSet { return Sign(Text("Ready"), "checkmark.circle", .green) }
        return Sign(wants == .nothing ? Text("Not installed") : Text("Not set up"), "circle.dashed", .gray)
    }
}

/// The owner's own machines as a provider: what runs on each.
struct LocalSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let studios = (app.studios.value ?? []).filter { $0.provider == "local" }
        LoadedContent(loaded: app.locals) { machines, _ in
            if !studios.isEmpty {
                RowSection("Pictures") {
                    ForEach(studios) { studio in
                        Row(title: Text(verbatim: studio.name)) { WorkIcon(symbol: "paintbrush", tint: Hue.gray.tint, size: Space.icon) } detail: {
                            if studio.problem.isEmpty { Sign(Text("ComfyUI is ready"), "checkmark.circle", .green) } else { Sign(Text(verbatim: studio.problem), "moon.zzz", .amber) }
                        } end: {
                            if studio.problem.isEmpty { Text("\(studio.models.count { $0.problem.isEmpty }) models").font(.app(.footnote)).foregroundStyle(Hue.gray.words) }
                        } under: {}
                    }
                }
            }
            ForEach(machines.filter { $0.servers.contains { !$0.models.isEmpty } }) { LocalShelf(place: $0) }
            if studios.isEmpty, !machines.contains(where: { $0.servers.contains { !$0.models.isEmpty } }) {
                EmptyScene("Nothing runs on your machines", systemImage: "memorychip", description: Text("Start ComfyUI, Ollama, LM Studio, llama.cpp, vLLM or Splash on one of them. It is found by itself, and no key is needed."))
            }
        }
        .follows(.locals, .studios)
    }
}

/// A provider of pictures or models that is not a program for sessions: its key and its address, and what came of them.
struct SetupSettings: View {
    var setup: Setup
    @State private var key = ""
    @State private var address = ""
    @State private var changes = false
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    private var asks: Bool { setup.wants != .nothing && (!setup.isSet || changes) }

    var body: some View {
        RowSection("Account") {
            Row(title: Text(verbatim: setup.name), endsInControl: true) { WorkIcon(symbol: SetupLook.symbol(setup.id), tint: Hue.gray.tint, size: Space.icon) } detail: { setup.sign } end: {
                if setup.isSet, setup.wants != .nothing {
                    HStack(spacing: 8) {
                        Button("New key") { withAnimation(Moves.room) { changes.toggle() } }
                        Act("Remove", symbol: "trash", role: .destructive, question: "Remove the key of \(setup.name) from your computer?") { try await app.make(.takeSetupAway(provider: setup.id)) }.labelStyle(.iconOnly)
                    }
                    .buttonStyle(.quiet).buttonBorderShape(.capsule).font(.app(.footnote, .medium))
                }
            } under: {}
            if setup.isSet, setup.draws > 0 || !setup.talkers.isEmpty || setup.spent > 0 {
                Row(title: setup.talkers.isEmpty ? Text("\(setup.draws) models for pictures") : Text("\(setup.draws) models for pictures, \(setup.talkers.count) for language")) { WorkIcon(symbol: "paintbrush", tint: Hue.gray.tint, size: Space.icon) } detail: {
                    if setup.wants != .nothing { Text("Spent from here this month").oneLine() }
                } end: { if setup.wants != .nothing { Text(setup.spent, format: .currency(code: "USD")) } } under: {}
            }
        }
        if asks { form.transition(.opacity) }
        Text(note).font(.app(.footnote)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
    }

    private var note: LocalizedStringResource {
        switch setup.id {
        case "fal": "Pictures and films for money. You see the price and agree each time. The key stays on your computer and is never shown again."
        case "litellm": "Your own gateway to models of others. The key stays on your computer and goes only to this address."
        default: "Draws with the subscription that its program is signed in to. There is no key to enter."
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            if setup.wants == .address { TextField(text: $address, prompt: Text(verbatim: "https://llm.example.net")) { Text("Address") }.keyboardType(.URL).modifier(Lined()) }
            SecureField("Key", text: $key).privacySensitive().modifier(Lined())
            Act("Save", symbol: "checkmark") {
                let given = key.trimmingCharacters(in: .whitespacesAndNewlines)
                key = ""
                try await app.make(.setUp(provider: setup.id, key: given, address: address.trimmingCharacters(in: .whitespacesAndNewlines)))
                changes = false
            }
            .buttonStyle(.prominent).buttonBorderShape(.capsule).disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || setup.wants == .address && address.isEmpty)
        }
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .onAppear { address = setup.address }
    }
}

private struct Lined: ViewModifier {
    @Environment(\.misotoTheme) private var theme

    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).font(.app(.callout)).padding(.horizontal, 12).frame(minHeight: Ground.touch)
            .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.ink.opacity(0.14)) }
    }
}
