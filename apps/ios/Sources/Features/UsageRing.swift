import MisotoMotion
import MisotoTheme
import SwiftUI

extension Provider {
    /// What is left of it where it works: its own word, or that of the first machine that has one.
    var quotas: [ProviderWindow] { windows.isEmpty ? environments?.first { !$0.windows.isEmpty }?.windows ?? [] : windows }
    /// What holds for all of its models: the week, and then the hours.
    var shared: [ProviderWindow] { quotas.shared }
    /// Of these, the one that runs out first. The quota of one model stops only that model, so it does not count here.
    var tightest: ProviderWindow? { shared.max { $0.used < $1.used } }
    /// Nobody is signed in to it on any machine that has it.
    var isSignedOut: Bool { let there = (environments ?? []).filter { $0.isInstalled != false }; return !there.isEmpty && there.allSatisfy { $0.isSignedIn == false } }
    /// The quota of a single model that is nearly gone.
    var scarce: ProviderWindow? { quotas.filter { !$0.model.isEmpty && $0.used >= 0.75 }.max { $0.used < $1.used } }
}

extension [ProviderWindow] {
    var shared: [ProviderWindow] { let all = filter(\.model.isEmpty); return all.filter { $0.name == "Week" } + all.filter { $0.name != "Week" } }
}

extension AppModel {
    /// How many days say what is used most.
    static let recently = 7

    /// The subscriptions that are used most, by what went through them in a week. Those without a quota are left out.
    func busiest(_ count: Int) -> [Provider] {
        let sums = usages[Self.recently]?.value?.sums.of(.provider, by: .tokens) ?? []
        func tokens(_ provider: Provider) -> Double { Double(sums.first { $0.id == provider.id }?.tokens ?? 0) }
        let all = (providers.value ?? []).filter { $0.tightest != nil }
        return all.enumerated().sorted { (tokens($0.element), -$0.offset) > (tokens($1.element), -$1.offset) }.prefix(count).map(\.element)
    }

    /// The subscription that runs out first, of all that work somewhere.
    var tightest: (provider: Provider, window: ProviderWindow)? {
        (providers.value ?? []).compactMap { provider in provider.tightest.map { (provider, $0) } }.max { $0.1.used < $1.1.used }
    }
}

/// How much is gone of what runs out first, or how far something is, as a ring.
struct UsageRing: View {
    var share: Double?
    var size: CGFloat = 16
    /// Where it does not stand for what runs out.
    var hue: Hue?
    var tint: SwiftUI.Color?
    /// How thick it is, where something stands in it.
    var line: CGFloat?
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let line = line ?? size / 6
        Circle().inset(by: line / 2).stroke(theme.ink.opacity(0.14), lineWidth: line)
            .overlay { if let share, share >= 0.005 { Circle().inset(by: line / 2).trim(from: 0, to: max(0.02, min(share, 1))).stroke(tint ?? (hue ?? .load(share)).tint.ink, style: .init(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(-90)) } }
            .frame(width: size, height: size).animation(Moves.news, value: share).accessibilityHidden(true)
    }
}

/// A provider within the ring of what runs out first there.
struct ProviderRing: View {
    var provider: Provider
    var size: CGFloat = 24
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let used = provider.tightest?.used ?? 0
        // Quiet until it runs out: the mark says whose it is, and a colour that it is time to look.
        UsageRing(share: used, size: size, tint: used < 0.75 ? theme.secondaryInk : nil, line: 1.5).overlay {
            // An even number of points, so that it is exactly in the middle and every edge of it is sharp.
            let inner = (size / 4).rounded() * 2
            if let tech = Tech(provider.id) { TechMark(tech: tech, size: inner) } else { Image(systemName: "cpu").font(.system(size: inner * 0.9)).foregroundStyle(theme.secondaryInk) }
        }
            .accessibilityElement().accessibilityLabel(Text(verbatim: provider.name)).accessibilityValue(Text(provider.tightest?.used ?? 0, format: .percent.precision(.fractionLength(0))))
    }
}
