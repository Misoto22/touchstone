import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Which model works, and how hard it thinks.
struct ModelChip: View {
    var providers: [Provider]
    /// The programs of the machine. One that cannot work there says why.
    var place: TalksPlace?
    /// The language models that run on that machine itself.
    var locals: [LocalModel] = []
    @Binding var provider: String
    @Binding var name: String
    @Binding var effort: String
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            ChipFace(words: Text(verbatim: Choice(provider: provider, name: name, effort: effort).title(in: providers))) {
                if let tech = Tech(provider) { TechMark(tech: tech) } else { Image(systemName: "cpu") }
            }
        }
        .buttonStyle(.plain).accessibilityLabel(Text("Model")).accessibilityIdentifier("model")
        .choosing($isOpen) { ModelSheet(providers: providers, place: place, locals: locals, provider: $provider, name: $name, effort: $effort) }
    }
}

private struct ModelSheet: View {
    var providers: [Provider]
    var place: TalksPlace?
    /// The language models that run on that machine itself.
    var locals: [LocalModel] = []
    @Binding var provider: String
    @Binding var name: String
    @Binding var effort: String
    @Namespace private var space
    @Environment(\.isPanel) private var isPanel
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let known = providers.first { $0.id == provider }, model = known?.models.first { $0.name == name }
        NavigationStack {
            SheetPage(Text("Model"), leaves: .close, spacing: isPanel ? 10 : Space.section) {
                    sellers
                    VStack(spacing: 0) {
                        if provider == "local" {
                            ForEach(locals) { each in
                                if each.name != locals.first?.name { Between() }
                                row(each.name, Text(verbatim: each.name), each.state == .loaded ? Text("In memory") : Text("Has to be loaded first"))
                            }
                        } else { row("", Text("As usual"), Text("What this machine is set to")) }
                        if !name.isEmpty, model == nil, provider != "local" { Between(); row(name, Text(verbatim: name), nil) }
                        ForEach(known?.models ?? []) { each in
                            Between()
                            row(each.name, Text(verbatim: each.title), Self.words(for: each.name).map { Text($0) })
                        }
                    }
                    .rows()
                    if let efforts = model?.efforts, !efforts.isEmpty { EffortLevels(efforts: efforts, effort: $effort).transition(.opacity.combined(with: .offset(y: 12))) }
            }
            .animation(Moves.news, value: provider).animation(Moves.news, value: name)
        }
        .sensoryFeedback(.selection, trigger: provider + name)
    }

    /// Side by side, all of them: one that is left out only raises the question where it is.
    private var sellers: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ForEach(offers) { offer in
                    let isChosen = offer.id == provider
                    Button { withAnimation(Moves.choice) { (provider, name, effort) = (offer.id, offer.id == "local" ? (locals.first { $0.state == .loaded } ?? locals.first)?.name ?? "" : "", "") } } label: {
                        VStack(spacing: isPanel ? 2 : 8) {
                            TechIcon(name: offer.id, symbol: "cpu", size: isPanel ? 26 : 36)
                            Text(verbatim: ProviderLook.name(offer.id)).font(.app(.footnote, .semibold, most: 1.3)).foregroundStyle(isChosen ? theme.ink : theme.secondaryInk).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .padding(.vertical, isPanel ? 6 : 12).frame(maxWidth: .infinity).modifier(SellerGround(isChosen: isChosen, space: space))
                        .overlay { if isChosen, !isPanel { RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous).strokeBorder(theme.accent, lineWidth: Ground.ring).matchedGeometryEffect(id: "chosen", in: space) } }
                        .opacity(offer.why == nil ? 1 : 0.5)
                    }
                    .buttonStyle(Pressable()).disabled(offer.why != nil).accessibilityAddTraits(isChosen ? .isSelected : [])
                    .accessibilityHint(offer.why.map { Text($0) } ?? Text(verbatim: ""))
                }
            }
            // Said once where several have the same reason.
            let missing = offers.compactMap { offer in offer.why.map { (ProviderLook.name(offer.id), String(localized: $0)) } }
            ForEach(Array(Set(missing.map(\.1))).sorted(), id: \.self) { why in
                Text(verbatim: "\(missing.filter { $0.1 == why }.map(\.0).formatted(.list(type: .and, width: .narrow))): \(why)").font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
            }
        }
    }

    private func row(_ id: String, _ title: Text, _ words: Text?) -> some View {
        Button { (name, effort) = (id, "") } label: {
            HStack(spacing: Space.gap) {
                VStack(alignment: .leading, spacing: 2) {
                    title.font(.app(.body, .medium)).foregroundStyle(theme.ink)
                    words?.font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
                }
                Spacer(minLength: 8)
                if id == name { Image(systemName: "checkmark").font(.app(.body, .semibold)).foregroundStyle(theme.accent).transition(.scale(scale: 0.4).combined(with: .opacity)) }
            }
            .padding(.horizontal, Space.margin).padding(.vertical, isPanel ? 6 : 11).frame(minHeight: isPanel ? 0 : 52).contentShape(.rect)
        }
        .buttonStyle(Pressable()).accessibilityAddTraits(id == name ? .isSelected : [])
    }

    /// What a family is good for. Nil where nothing sure is known.
    private static func words(for name: String) -> LocalizedStringResource? {
        if name.contains("fable") { return "The hardest problems" }
        if name.contains("opus") { return "Complex work and every day" }
        if name.contains("sonnet") { return "Quick, for simpler work" }
        if name.contains("haiku") { return "The fastest answers" }
        return nil
    }

    private struct Offer: Identifiable {
        var id: String
        /// Why it cannot work there, or nil.
        var why: LocalizedStringResource?
    }

    private var offers: [Offer] {
        ["claude", "codex", "gemini", "grok"].map { id in
            guard let place, place.isKnown else { return Offer(id: id) }
            guard let program = place.programs.first(where: { $0.id == id }) else { return Offer(id: id, why: "No sessions with it yet") }
            if !program.isInstalled { return Offer(id: id, why: "Not installed on \(place.name)") }
            return Offer(id: id, why: program.isSignedIn ? nil : "Signed out on \(place.name)")
        } + (locals.isEmpty ? [] : [Offer(id: "local")])
    }
}

/// How hard it thinks, as steps that a finger runs along.
private struct EffortLevels: View {
    var efforts: [String]
    @Binding var effort: String
    @Environment(\.isPanel) private var isPanel
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let at = efforts.firstIndex(of: effort)
        let tall: CGFloat = isPanel ? 24 : 48
        VStack(alignment: .leading, spacing: isPanel ? 6 : 14) {
            HStack {
                Text("Effort").font(.app(.body, .medium)).foregroundStyle(theme.ink)
                Spacer()
                (at.map { Text(verbatim: efforts[$0]) } ?? Text("As usual")).font(.app(.body, .semibold)).foregroundStyle(at == nil ? theme.secondaryInk : theme.accent).contentTransition(.numericText())
                if at != nil { Button("As usual", systemImage: "arrow.counterclockwise") { withAnimation(Moves.choice) { effort = "" } }.labelStyle(.iconOnly).font(.footnote.weight(.semibold)).buttonStyle(.plain).foregroundStyle(theme.secondaryInk).frame(width: 32, height: 32) }
            }
            .frame(minHeight: 32)
            GeometryReader { room in
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(efforts.indices, id: \.self) { step in
                        RoundedRectangle(cornerRadius: 7, style: .continuous).fill(step <= at ?? -1 ? AnyShapeStyle(theme.accent.opacity(0.45 + 0.55 * Double(step + 1) / Double(efforts.count))) : AnyShapeStyle(theme.ink.opacity(0.08)))
                            .frame(height: tall * (1 + 2 * CGFloat(step + 1) / CGFloat(efforts.count)) / 3).frame(maxWidth: .infinity)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom).contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { touch in
                    let step = min(max(Int(touch.location.x / max(room.size.width, 1) * CGFloat(efforts.count)), 0), efforts.count - 1)
                    if efforts[step] != effort { withAnimation(Moves.choice) { effort = efforts[step] } }
                })
            }
            .frame(height: tall)
            HStack { Text("Quicker"); Spacer(); Text("More thorough") }.font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
        }
        .modifier(OnCard(isOn: !isPanel))
        .sensoryFeedback(.selection, trigger: effort)
        .accessibilityElement(children: .ignore).accessibilityLabel(Text("Effort")).accessibilityValue(at.map { Text(verbatim: efforts[$0]) } ?? Text("As usual"))
        .accessibilityAdjustableAction { way in
            let next = (at ?? -1) + (way == .increment ? 1 : -1)
            effort = efforts.indices.contains(next) ? efforts[next] : next < 0 ? "" : effort
        }
    }
}

/// Behind a provider: a card in a sheet, and in a panel only behind the chosen one.
private struct SellerGround: ViewModifier {
    var isChosen: Bool
    var space: Namespace.ID
    @Environment(\.isPanel) private var isPanel
    @Environment(\.misotoTheme) private var theme

    func body(content: Content) -> some View {
        if isPanel {
            content.background { if isChosen { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.ink.opacity(0.07)).matchedGeometryEffect(id: "chosen", in: space) } }
        } else { content.card() }
    }
}

private struct OnCard: ViewModifier {
    var isOn: Bool

    func body(content: Content) -> some View { if isOn { content.padding(Space.margin).card() } else { content } }
}
