import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// What is left of every subscription, beside each other or one by itself, from wherever one is.
struct UsageGlance: View {
    /// To the page with all figures, or to where providers are set up.
    var go: (Way) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    /// Nil: all of them.
    @State private var chosen: String?

    enum Way { case figures, providers }

    var body: some View {
        NavigationStack {
            SheetPage(Text("Usage"), leaves: .close, spacing: 20) {
                LoadedContent(loaded: app.providers) { providers, _ in
                    let there = providers.filter { !$0.isNowhere }
                    if there.count > 1 { switcher(there) }
                    // All of them are laid out, so that nothing moves or grows when another is chosen.
                    ZStack(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 12) { all(there); LocalLine(isWay: false) }.shown(chosen == nil)
                        ForEach(there) { provider in one(provider).shown(chosen == provider.id) }
                    }
                }
                HStack(spacing: 8) {
                    Button("All figures", systemImage: "chart.bar.xaxis") { go(.figures) }
                    Button("Providers", systemImage: "slider.horizontal.3") { go(.providers) }
                }
                .buttonStyle(.quiet).font(.app(.footnote, .medium))
            }
        }
        .follows(.providers, .usage(days: AppModel.recently), .locals, .studios)
    }

    private func switcher(_ providers: [Provider]) -> some View {
        HStack(spacing: 2) {
            tab(nil, Text("All"), isNamed: true) { Image(systemName: "square.grid.2x2").font(.system(size: 13)) }
            ForEach(providers) { provider in tab(provider.id, Text(verbatim: provider.name)) { ProviderIcon(id: provider.id, size: 18) } }
        }
        .padding(.leading, -8)
    }

    private func tab(_ id: String?, _ name: Text, isNamed: Bool = false, @ViewBuilder mark: () -> some View) -> some View {
        let isOn = chosen == id
        return Button { withAnimation(Moves.choice) { chosen = id } } label: {
            HStack(spacing: 6) {
                mark()
                if isNamed { name.font(.app(.footnote, .medium)).lineLimit(1).fixedSize() }
            }
            .foregroundStyle(theme.ink).padding(.horizontal, 8).frame(minWidth: Ground.touch, minHeight: Ground.touch).background(theme.ink.opacity(isOn ? 0.08 : 0), in: .rect(cornerRadius: 8, style: .continuous)).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func all(_ providers: [Provider]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            heads(Text("Used"))
            ForEach(providers) { provider in
                Button { withAnimation(Moves.choice) { chosen = provider.id } } label: {
                    HStack(spacing: 10) {
                        ProviderIcon(id: provider.id, size: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: provider.name).font(.app(.subheadline, .medium)).foregroundStyle(theme.ink)
                            if let scarce = provider.scarce {
                                Text("\(scarce.model) \(scarce.used, format: .percent.precision(.fractionLength(0)))").font(.app(.caption)).foregroundStyle(Hue.load(scarce.used).words)
                            } else if !provider.plan.isEmpty { Text(verbatim: provider.plan).font(.app(.caption)).foregroundStyle(theme.secondaryInk) }
                        }
                        Spacer(minLength: 8)
                        if provider.shared.isEmpty { Text(provider.isSignedOut ? "Not signed in" : "It does not say what is left").font(.app(.footnote)).foregroundStyle(theme.secondaryInk) } else { rings(provider.shared) }
                    }
                    .lineLimit(1).frame(minHeight: 36)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            }
        }
    }

    /// What stands in the columns, said once over all of them.
    private func heads(_ name: Text) -> some View {
        HStack(spacing: 10) {
            name.frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Span.allCases, id: \.self) { Text($0.title).frame(width: Span.width, alignment: .leading) }
        }
        .font(.app(.caption, .medium)).foregroundStyle(theme.secondaryInk).lineLimit(1)
    }

    /// Each always in its own column, also where the other is missing.
    private func rings(_ windows: [ProviderWindow]) -> some View {
        ForEach(Span.allCases, id: \.self) { span in
            HStack(spacing: 8) {
                if let window = windows.first(where: { $0.name == span.rawValue }) {
                    UsageRing(share: window.used, size: 22)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(window.used, format: .percent.precision(.fractionLength(0))).font(.app(.subheadline, .semibold)).monospacedDigit()
                            .foregroundStyle(window.used < 0.75 ? theme.ink : Hue.load(window.used).words)
                        if let resets = window.resets, resets > .now {
                            Label { Text(verbatim: left(until: resets)) } icon: { Image(systemName: "arrow.clockwise").font(.system(size: 8, weight: .semibold)) }
                                .labelIconToTitleSpacing(3).font(.app(.caption)).foregroundStyle(theme.secondaryInk)
                                .accessibilityLabel(Text("Resets \(resets, format: .relative(presentation: .named, unitsStyle: .abbreviated))"))
                        }
                    }
                } else { Text(verbatim: "–").foregroundStyle(theme.secondaryInk.opacity(0.5)) }
            }
            .frame(width: Span.width, alignment: .leading)
        }
    }

    private func left(until time: Date) -> String {
        Duration.seconds(time.timeIntervalSinceNow).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 1))
    }

    private enum Span: String, CaseIterable {
        case week = "Week", hours = "5 hours"
        static let width: CGFloat = 84
        var title: LocalizedStringResource { self == .week ? LocalizedStringResource("window.week", defaultValue: "Week") : "5 hours" }
    }

    private func one(_ provider: Provider) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: [provider.name, provider.plan].filter { !$0.isEmpty }.joined(separator: " · ")).font(.app(.subheadline, .medium)).foregroundStyle(theme.ink)
            let places = (provider.environments ?? []).filter { !$0.windows.isEmpty }
            if places.count > 1 {
                heads(Text("Used"))
                ForEach(places) { place in
                    HStack(spacing: 10) {
                        if let machine = app.control.value?.machines.first(where: { $0.id == place.machine }) { SystemMark(kind: machine.kind, size: 16).frame(width: 22) }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: place.name).font(.app(.subheadline)).foregroundStyle(theme.ink)
                            if let account = place.accountName, !account.isEmpty { Text(verbatim: account).font(.app(.caption)).foregroundStyle(theme.secondaryInk) }
                        }
                        Spacer(minLength: 8)
                        rings(place.windows.shared)
                    }
                    .lineLimit(1).frame(minHeight: 36).accessibilityElement(children: .combine)
                }
            } else if provider.quotas.isEmpty { Text("It does not say what is left").font(.app(.footnote)).foregroundStyle(theme.secondaryInk) } else { lines(provider.quotas) }
            if let sum = app.usages[AppModel.recently]?.value?.sums.of(.provider, by: .tokens).first(where: { $0.id == provider.id }), sum.tokens > 0 {
                Figures(items: [(UsageMeasure.tokens.words(sum.amount(.tokens)), "Tokens in 7 days"), (UsageMeasure.cost.words(sum.amount(.cost)), "At API prices")])
            }
        }
    }

    private func lines(_ windows: [ProviderWindow]) -> some View {
        VStack(alignment: .leading, spacing: 16) { ForEach(Array(windows.enumerated()), id: \.offset) { _, window in WindowLine(window: window) } }
    }
}

private extension View {
    /// Keeps its room while another stands in its place.
    func shown(_ isShown: Bool) -> some View { opacity(isShown ? 1 : 0).allowsHitTesting(isShown).accessibilityHidden(!isShown) }
}
