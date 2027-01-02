import MisotoComponents
import MisotoTheme
import SwiftUI

/// What is left of every subscription, and what went through them.
struct UsagePart: View {
    @State private var days = AppModel.recently
    @State private var measure = UsageMeasure.tokens
    @Environment(AppModel.self) private var app
    @Environment(Panel.self) private var panel

    var body: some View {
        LoadedContent(loaded: app.providers) { providers, _ in
            Quotas(providers: providers.filter { !$0.isNowhere }) { (panel.part, panel.provider) = (.providers, $0) }
        }
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Options(title: "Measure", choices: [(.tokens, "Tokens"), (.cost, "API cost")], selection: $measure)
                Spacer(minLength: 8)
                Options(title: "Period", choices: [(7, "7 days"), (30, "30 days")], selection: $days)
            }
            LoadedContent(loaded: app.usages[days] ?? Loaded()) { usage, _ in
                VStack(alignment: .leading, spacing: Space.section) {
                    UsageDays(usage: usage, measure: measure, side: .provider)
                    UsageShares(title: "By model", sums: usage.sums.of(.model, by: measure), total: usage.sums.total(measure), measure: measure, colour: usage.colour(of:)) { ProviderIcon(id: $0.provider, size: Ground.sign) }
                }
            }
        }
        // The other period is there before somebody asks for it.
        .task { for other in [7, 30] where app.usages[other]?.value == nil { await app.readUsage(days: other) } }
        .follows(.providers, .usage(days: days))
    }
}

/// All subscriptions in one table: a quota stands under its name, which is said once.
private struct Quotas: View {
    var providers: [Provider]
    var signIn: (String) -> Void
    @Environment(\.misotoTheme) private var theme

    private enum Column: Hashable {
        case week, hours, model

        var title: LocalizedStringResource {
            switch self {
            case .week: LocalizedStringResource("window.week", defaultValue: "Week")
            case .hours: "5 hours"
            case .model: "One model"
            }
        }

        func holds(_ window: ProviderWindow) -> Bool {
            switch self {
            case .week: window.name == "Week"
            case .hours: window.model.isEmpty && window.name != "Week"
            case .model: !window.model.isEmpty
            }
        }
    }

    /// An account, or machines that say the same: they are signed in to one.
    private struct Line: Identifiable {
        var names: [String], windows: [ProviderWindow]
        /// Of an account: what it pays for, whether it works now and whether somebody is signed in.
        var plan = "", isOn = false, isOut = false
        var id: String { names.joined() }

        func isSame(_ others: [ProviderWindow]) -> Bool {
            windows.count == others.count && zip(windows, others).allSatisfy { $0.name == $1.name && $0.used == $1.used && abs(($0.resets ?? .now).timeIntervalSince($1.resets ?? .now)) < 300 }
        }
    }

    private var columns: [Column] { [.week, .hours, .model].filter { column in providers.contains { lines($0).contains { $0.windows.contains(where: column.holds) } } } }

    var body: some View {
        let columns = columns
        VStack(alignment: .leading, spacing: 0) {
            row(columns) { Text("Used") } cell: { Text($0.title) }
                .font(.system(size: 12, weight: .medium)).foregroundStyle(theme.secondaryInk).frame(height: 32)
            ForEach(providers) { provider in
                Rectangle().fill(theme.hairline).frame(height: 1)
                let lines = lines(provider)
                VStack(alignment: .leading, spacing: 0) {
                    if lines.count == 1 { quotas(lines[0], columns) { name(provider) } } else {
                        HStack {
                            name(provider)
                            Spacer(minLength: 8)
                            if lines.isEmpty { if provider.isSignedOut { Button("Sign in") { signIn(provider.id) }.buttonStyle(.quiet) } else { Text("It does not say what is left").font(.system(size: 13)).foregroundStyle(theme.secondaryInk) } }
                        }
                        .frame(height: lines.isEmpty ? 60 : 44)
                        ForEach(lines) { line in
                            quotas(line, columns, signIn: line.isOut ? { signIn(provider.id) } : nil) { label(line) }
                        }
                    }
                }
                .padding(.bottom, lines.count > 1 ? 8 : 0)
            }
            Rectangle().fill(theme.hairline).frame(height: 1)
        }
    }

    private func lines(_ provider: Provider) -> [Line] {
        if provider.accounts.count > 1 {
            let accounts = provider.accounts.map { Line(names: [$0.title], windows: $0.windows, plan: $0.plan, isOn: $0.isOn, isOut: $0.isSignedIn == false) }
            // What works here is one of them. Elsewhere it may be another.
            let others = (provider.environments ?? []).dropFirst().filter { there in !there.windows.isEmpty && !accounts.contains { $0.isSame(there.windows) } }
            return accounts + Self.joined(others)
        }
        let places = (provider.environments ?? []).filter { !$0.windows.isEmpty }
        if places.isEmpty { return provider.windows.isEmpty ? [] : [Line(names: [], windows: provider.windows)] }
        return Self.joined(places)
    }

    /// Machines that say the same are one line.
    private static func joined(_ places: [ProviderThere]) -> [Line] {
        places.reduce(into: []) { lines, place in
            if let same = lines.firstIndex(where: { $0.isSame(place.windows) }) { lines[same].names.append(place.name) } else { lines.append(Line(names: [place.name], windows: place.windows)) }
        }
    }

    private func name(_ provider: Provider) -> some View {
        HStack(spacing: 12) {
            ProviderIcon(id: provider.id, size: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: provider.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.ink)
                if provider.isSignedOut, provider.quotas.isEmpty { Text("Not signed in").font(.system(size: 12)).foregroundStyle(theme.secondaryInk) } else if !provider.plan.isEmpty, provider.accounts.count < 2 {
                    Text(verbatim: provider.plan).font(.system(size: 12)).foregroundStyle(theme.secondaryInk)
                }
            }
            .lineLimit(1)
        }
    }

    /// What tells one account from another, under the words of the provider.
    private func label(_ line: Line) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: line.names.formatted(.list(type: .and, width: .narrow))).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.ink)
            if !line.plan.isEmpty || line.isOn {
                HStack(spacing: 4) {
                    if !line.plan.isEmpty { Text(verbatim: line.plan) }
                    if !line.plan.isEmpty, line.isOn { Text(verbatim: "·") }
                    if line.isOn { Text(LocalizedStringResource("account.used", defaultValue: "In use")) }
                }
                .font(.system(size: 12)).foregroundStyle(theme.secondaryInk)
            }
        }
        .lineLimit(1).padding(.leading, 36)
    }

    private func quotas(_ line: Line, _ columns: [Column], signIn: (() -> Void)? = nil, @ViewBuilder name: () -> some View) -> some View {
        row(columns, name: name) { column in
            if let signIn { if column == columns.first { Button("Sign in", action: signIn).buttonStyle(.quiet) } } else
            if let window = line.windows.filter(column.holds).max(by: { $0.used < $1.used }) { Quota(window: window) } else { Text(verbatim: "–").foregroundStyle(theme.secondaryInk.opacity(0.5)).accessibilityHidden(true) }
        }
        .frame(height: 60)
    }

    /// Every column as wide as the others, in all the rows.
    private func row(_ columns: [Column], @ViewBuilder name: () -> some View, @ViewBuilder cell: @escaping (Column) -> some View) -> some View {
        HStack(spacing: 16) {
            name().frame(maxWidth: .infinity, alignment: .leading)
            ForEach(columns, id: \.self) { cell($0).frame(maxWidth: .infinity, alignment: .leading) }
        }
    }
}

private struct Quota: View {
    /// Never in weeks: the last day of seven is not "a week".
    private static let soon = Date.RelativeFormatStyle(allowedFields: [.day, .hour, .minute], presentation: .numeric, unitsStyle: .abbreviated)
    var window: ProviderWindow
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            UsageRing(share: window.used, size: 32, line: 4)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(window.used, format: .percent.precision(.fractionLength(0))).font(.system(size: 16, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(window.used < 0.75 ? theme.ink : Hue.load(window.used).words).contentTransition(.numericText(value: window.used))
                    if !window.model.isEmpty { Text(verbatim: window.model).font(.system(size: 12)).foregroundStyle(theme.secondaryInk) }
                }
                if let resets = window.resets, resets > .now {
                    Text("Resets \(resets, format: Self.soon)").font(.system(size: 12)).foregroundStyle(theme.secondaryInk).help(Text(resets, format: .dateTime.weekday(.wide).day().month().hour().minute()))
                }
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}
