import MisotoCharts
import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// What is at Cloudflare. First whether it runs, what it costs and what needs its owner, and then the Workers, what they keep and the sites.
struct CloudflarePage: View {
    @Environment(AppModel.self) private var app
    @State private var part = Part.overview

    private enum Part: CaseIterable {
        case overview, costs, workers, storage, sites

        var name: LocalizedStringResource {
            switch self { case .overview: "Overview"; case .costs: "Costs"; case .workers: "Workers"; case .storage: "Storage"; case .sites: "Sites" }
        }
        var symbol: String {
            switch self { case .overview: "gauge.with.dots.needle.33percent"; case .costs: "dollarsign.circle"; case .workers: "bolt"; case .storage: "externaldrive"; case .sites: "globe" }
        }

        /// What was read and is empty has no page.
        func isThere(_ told: Cloudflare?) -> Bool {
            switch self {
            case .overview: true
            case .costs: told?.bills?.isEmpty == false
            case .workers: told?.workers?.isEmpty == false
            case .storage: told?.stores?.isEmpty == false
            case .sites: told?.sites?.isEmpty == false
            }
        }
    }

    var body: some View {
        let parts = Part.allCases.filter { $0.isThere(app.cloudflare.value) }
        SidePages(selection: $part, choices: parts.map { .init(value: $0, name: $0.name, symbol: $0.symbol) }, refresh: app.readCloudflare) { part in
            LoadedContent(loaded: app.cloudflare) { told, at in
                if !told.isOn {
                    ToConnect(tech: "cloudflare", symbol: "link", title: "See what runs and what it costs", words: "Sign in with `cf auth login` on your computer, and write `cloudflare = true` in `machines.toml`.")
                } else {
                    switch part {
                    case .overview: CloudflareOverview(told: told, at: at)
                    case .costs: ForEach(told.bills ?? []) { CloudflareCosts(bill: $0, namesAccount: (told.bills?.count ?? 0) > 1) }
                    case .workers: ShortSection("Workers", items: told.workers ?? [], most: 9, texts: { [$0.name, $0.project, $0.environment] + $0.domains }) { CloudflareWorkerRow(worker: $0, at: at) }
                    case .storage: ShortSection("Storage", items: (told.stores ?? []).map(Kept.init), most: 9, texts: { [$0.store.name, String(localized: ProductLook(kind: $0.store.kind).name)] + $0.store.users }) { StoreRow(store: $0.store) }
                    case .sites: ShortSection("Sites", items: told.sites ?? [], most: 9, texts: { [$0.name, $0.project] }) { CloudflareSiteRow(site: $0) }
                    }
                }
            }
        }
        .named("Cloudflare")
        .toolbar {
            BarItem { if let url = URL(string: "https://dash.cloudflare.com") { Link(destination: url) { Label("Open Cloudflare", systemImage: "safari") } } }
        }
        .follows(.cloudflare)
    }

    /// The number of one may be that of another of another kind.
    fileprivate struct Kept: Identifiable {
        var store: CloudflareStore
        var id: String { "\(store.kind) \(store.account) \(store.id)" }
    }
}

private struct CloudflareOverview: View {
    var told: Cloudflare
    var at: Date
    @Environment(\.misotoTheme) private var theme

    private struct Limit: Identifiable {
        var account: String
        var meter: CloudflareMeter
        var id: String { "\(account) \(meter.id)" }
    }

    var body: some View {
        if let workers = told.workers { Lead(sentence: sentence(workers), facts: facts(workers)) }
        ForEach(told.bills ?? []) { CostCard(bill: $0, namesAccount: (told.bills?.count ?? 0) > 1) }
        if told.bills == nil, told.problem.isEmpty { Pending(minHeight: 240) }
        ShortSection("Needs you", items: told.alerts, most: 3) { CloudflareAlertRow(alert: $0, at: at) }
        let limits = limits
        if !limits.isEmpty {
            VStack(alignment: .leading, spacing: Space.title) {
                SectionTitle(title: Text("Within the plan"), note: Text("by the end of the period"))
                SmallTiles {
                    ForEach(limits) { limit in
                        let meter = limit.meter, share = meter.share ?? 0
                        SmallTile(title: Text(ProductLook(meter: meter.id).name), detail: Text("\(share.formatted(.percent.precision(.fractionLength(0)))) of \(amount(meter.included, meter.unit))"), way: .cloudflareMeter(limit.account, meter.id)) { MeterRing(meter) }
                    }
                }
            }
        }
        if !told.problem.isEmpty { Sign(Text(verbatim: told.problem), "exclamationmark.triangle", .amber).font(.app(.subheadline)) }
        if !told.withheld.isEmpty {
            Text("The login of `cf` may not read everything. Sign in again with `cf auth login` and allow analytics to see \(told.withheld.map(Self.part).formatted(.list(type: .and))).").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Those nearest to their end. What is hardly used says nothing, and what is beyond it is in the costs already.
    private var limits: [Limit] {
        let all = (told.bills ?? []).flatMap { bill in bill.meters.map { Limit(account: bill.account, meter: $0) } }.filter { (0.01...1).contains($0.meter.share ?? 0) }
        return Array(all.sorted { ($0.meter.share ?? 0) > ($1.meter.share ?? 0) }.prefix(6))
    }

    private func sentence(_ workers: [CloudflareWorker]) -> Text {
        let failing = workers.count { $0.standing == .failing || $0.standing == .worse }, broken = (told.sites ?? []).count { $0.standing == .broken || $0.standing == .failing }
        return switch (failing, broken) {
        case (0, 0): workers.isEmpty ? Text("No Worker runs here.") : Text("All \(workers.count) Workers run well.")
        case (_, 0): Text("\(failing) of \(workers.count) Workers fail more than usual.")
        case (0, _): Text("The Workers run well, \(broken) sites do not.")
        default: Text("\(failing) of \(workers.count) Workers fail more than usual, and \(broken) sites need you.")
        }
    }

    private func facts(_ workers: [CloudflareWorker]) -> Text? {
        let counts = workers.compactMap(\.now), all = counts.reduce(0) { $0 + $1.requests }
        return counts.isEmpty || all == 0 ? nil : Text("\(short(Int(all))) requests in 24 hours, \(portion(counts.reduce(0) { $0 + $1.errors } / all)) of them failed")
    }

    private static func part(_ name: String) -> String {
        switch name {
        case "workers": String(localized: "the requests of Workers")
        case "sites": String(localized: "the visits of sites")
        default: String(localized: "all costs")
        }
    }
}

/// What the period costs so far and will have cost, and on which days that came together.
private struct CostCard: View {
    var bill: CloudflareBill
    var namesAccount: Bool
    @State private var counts = Counted.money
    @Environment(\.misotoTheme) private var theme

    private enum Counted { case money, requests }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    if namesAccount { Text(verbatim: bill.account).font(.app(.footnote, .medium)).foregroundStyle(theme.secondaryInk) }
                    Text(verbatim: dollars(bill.spent)).font(.app(.title)).monospacedDigit().foregroundStyle(theme.ink).contentTransition(.numericText(value: bill.spent))
                    Text("About \(dollars(bill.total)) by \(bill.ends, format: .dateTime.day().month())").font(.app(.subheadline)).foregroundStyle(theme.secondaryInk)
                    if let before = bill.before { Text("\(dollars(before.total)) in the period before").font(.app(.subheadline)).foregroundStyle(theme.secondaryInk) }
                }
                Spacer(minLength: 8)
                if bill.days.count > 1, !bill.money.isEmpty, !bill.requests.isEmpty { WordSwitch(selection: $counts, choices: [(.money, "Beyond the plan"), (.requests, "Requests")]) }
            }
            let shown = bill.money.isEmpty || counts == .requests ? bill.requests : bill.money, isMoney = counts == .money && !bill.money.isEmpty
            if bill.days.count > 1, !shown.isEmpty {
                MisotoBarChart(
                    categories: bill.days.map { dayName($0) },
                    series: shown.map { let look = ProductLook.series($0.product); return ChartSeries(look.name, values: $0.values, color: look.colour) },
                    arrangement: .stacked, format: isMoney ? ChartValueFormat { dollars($0) } : ChartValueFormat { short(Int($0)) },
                    height: 130, title: isMoney ? String(localized: "Costs by day") : String(localized: "Requests by day")
                )
                .chartIdentity("\(bill.account) \(isMoney)")
            }
        }
        .padding(Space.margin).card()
    }
}

/// One thing that needs its owner, which leads to where it is.
private struct CloudflareAlertRow: View {
    var alert: CloudflareAlert
    var at: Date

    var body: some View {
        NavigationLink(value: way) {
            Row(title: alert.kind == .passes ? Text(ProductLook(meter: alert.target).name) : Text(verbatim: alert.name), way: .on) {
                WorkIcon(symbol: symbol, tint: hue.tint, size: Space.icon)
            } detail: { words.oneLine() } end: { if alert.kind == .passes, alert.cost > 0 { Text(verbatim: "+\(dollars(alert.cost))") } } under: {}
        }
        .buttonStyle(Pressable())
    }

    private var way: Place {
        switch alert.kind {
        case .passes: .cloudflareMeter(alert.name, alert.target)
        case .workerFailing, .workerWorse, .forgotten: .cloudflareWorker(alert.target)
        default: .cloudflareSite(alert.target)
        }
    }

    private var hue: Hue { switch alert.kind { case .astray, .certificate, .siteFailing, .workerFailing: .red; default: .amber } }

    private var symbol: String {
        switch alert.kind {
        case .astray, .dangling: "link"
        case .certificate, .certificateEnds: "lock"
        case .siteFailing, .workerFailing, .workerWorse: "exclamationmark.triangle"
        case .passes: "gauge.with.dots.needle.100percent"
        case .forgotten: "moon.zzz"
        }
    }

    private var words: Text {
        switch alert.kind {
        case .astray: Text("Does not lead to Cloudflare yet")
        case .certificate: Text("Its certificate is not valid")
        case .siteFailing, .workerFailing: Text("\(portion(alert.rate)) of the answers fail")
        case .workerWorse: Text("\(portion(alert.rate)) fail, more than the day before")
        case .passes: alert.at.map { Text("What is included lasts until \($0, format: .dateTime.day().month())") } ?? Text("More than is included")
        case .certificateEnds: Text("Certificate ends \(alert.at ?? at, format: .dateTime.day().month())")
        case .dangling: Text("A name leads nowhere")
        case .forgotten: Text("Deployed \(ago(alert.at ?? at, at: at)), and still costs \(dollars(alert.cost))")
        }
    }
}

/// Why it costs that: what goes beyond the plan and who caused it, what is still within it, and the plans.
private struct CloudflareCosts: View {
    var bill: CloudflareBill
    var namesAccount: Bool
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        if namesAccount { Text(verbatim: bill.account).font(.app(.headline)).foregroundStyle(theme.ink) }
        ShortSection("Costs extra", items: bill.meters.filter { ($0.cost ?? 0) > 0 }, most: 6) { row($0) }
        ShortSection("Within the plan", items: bill.meters.filter { ($0.cost ?? 0) == 0 }, most: 5) { row($0) }
        ShortSection("Plans", items: bill.plans, most: 4) { plan in
            Row(title: Text(verbatim: plan.domain.isEmpty ? plan.name : plan.domain)) { TechIcon(name: plan.name.hasPrefix("Workers") ? "cloudflareworkers" : "cloudflare", symbol: "cloud") } detail: {
                (plan.renews.map { plan.ends ? Text("Ends \($0, format: .dateTime.day().month().year())") : Text("Renews \($0, format: .dateTime.day().month().year())") } ?? Text(verbatim: plan.name)).oneLine()
            } end: {
                let price = plan.price.formatted(.currency(code: plan.currency).presentation(.narrow).precision(.fractionLength(0)))
                plan.isMonthly ? Text("\(price) a month") : plan.every == "yearly" ? Text("\(price) a year") : Text(verbatim: price)
            } under: {}
        }
        VStack(alignment: .leading, spacing: 6) {
            if !bill.unread.isEmpty { Text("Cloudflare did not answer about \(bill.unread.map { String(localized: ProductLook(meter: $0).name) }.formatted(.list(type: .and)))").foregroundStyle(Hue.amber.words) }
            Text("Worked out from your usage and the public prices. The invoice has the last word.").foregroundStyle(theme.secondaryInk)
        }
        .font(.app(.footnote)).fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ meter: CloudflareMeter) -> some View {
        NavigationLink(value: Place.cloudflareMeter(bill.account, meter.id)) {
            Row(title: Text(ProductLook(meter: meter.id).name), way: .on) { MeterRing(meter) } detail: { meter.words.oneLine() } end: {
                if let cost = meter.cost, cost > 0 { Text(verbatim: dollars(cost)) } else if let share = meter.share { Text(share, format: .percent.precision(.fractionLength(0))).font(.app(.subheadline).monospacedDigit()) }
            } under: {}
        }
        .buttonStyle(Pressable())
    }
}

extension CloudflareMeter {
    /// What was used of what is included, and by whom most of it.
    fileprivate var words: Text {
        let most = parts.first.flatMap { $0.used > used / 2 && parts.count > 1 && !$0.name.isEmpty ? $0.name.split(separator: "/").last.map(String.init) : nil }
        let sum = included == 0 ? Text(verbatim: amount(used, unit)) : daily ? Text("\(amount(days.map(\.used).max() ?? 0, unit)) of \(amount(included, unit)) on the fullest day") : Text("\(amount(used, unit)) of \(amount(included, unit))")
        if let passes { return Text("\(sum), lasts until \(passes, format: .dateTime.day().month())") }
        return most.map { Text("\(sum), mostly \($0)") } ?? sum
    }
}

/// Where data is kept: who uses it, how large it is, and what it costs.
private struct StoreRow: View {
    var store: CloudflareStore
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let look = ProductLook(kind: store.kind)
        Row(title: Text(verbatim: store.name)) { TechIcon(name: look.tech, symbol: look.symbol) } detail: {
            (store.users.isEmpty ? Text("\(Text(look.name)) · no Worker uses it") : Text(verbatim: "\(String(localized: look.name)) · \(store.users.formatted(.list(type: .and, width: .narrow)))")).oneLine()
        } end: {
            VStack(alignment: .trailing, spacing: 2) {
                if let size = store.size { Text(verbatim: bytes(size)) } else if let count = store.operations { Text("\(short(Int(count))) operations") }
                if store.cost >= 0.01 { Text(verbatim: dollars(store.cost)).font(.app(.footnote).monospacedDigit()).foregroundStyle(theme.secondaryInk) } else if let growth = store.growth, let size = store.size, growth > size * 0.05 {
                    Text("+\(bytes(growth)) this period").font(.app(.footnote).monospacedDigit()).foregroundStyle(theme.secondaryInk)
                }
            }
            .font(.app(.subheadline).monospacedDigit())
        } under: {}
    }
}
