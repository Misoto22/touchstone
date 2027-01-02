import MisotoCharts
import MisotoComponents
import MisotoTheme
import SwiftUI

/// One thing that Cloudflare counts: how much of what is included is used, on which days, and by whom.
struct CloudflareMeterPage: View {
    var account: String
    var id: String
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let look = ProductLook(meter: id)
        Page(refresh: app.readCloudflare) {
            LoadedContent(loaded: app.cloudflare) { told, _ in
                if let bill = told.bills?.first(where: { $0.account == account }), let meter = bill.meters.first(where: { $0.id == id }) {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(spacing: 14) {
                            MeterRing(meter, size: 52)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: amount(meter.used, meter.unit)).font(.app(.title2).monospacedDigit()).foregroundStyle(theme.ink).contentTransition(.numericText())
                                included(meter).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk)
                            }
                            Spacer(minLength: 0)
                        }
                        if let passes = meter.passes { Sign(Text("What is included lasts until \(passes, format: .dateTime.day().month())"), "exclamationmark.triangle", .amber).font(.app(.subheadline)) }
                        let sums = sums(meter, bill)
                        if !sums.isEmpty { Figures(items: sums) }
                        if meter.days.count > 1 {
                            MisotoBarChart(
                                categories: meter.days.map { dayName($0.day) },
                                series: [ChartSeries(String(localized: look.name), values: meter.days.map { $0.used / (meter.unit == "ms" ? 60_000 : 1) }, color: ProductLook.series(meter.product).colour)],
                                format: ChartValueFormat { meter.unit == "ms" ? "\(short(Int($0)))m" : amount($0, meter.unit) }, height: 150, title: String(localized: "By day")
                            )
                        }
                    }
                    .padding(Space.margin).card()
                    ShortSection("Used by", items: meter.parts.enumerated().map { Share(id: $0.offset, part: $0.element) }, most: 6, texts: { [$0.part.name] }) { part($0.part, of: meter, look, told) }
                    if meter.share == nil { Text("Writing costs more than reading, and Cloudflare does not say which it was.").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true) }
                    if let since = meter.since { Text("Cloudflare has figures from \(dayName(since)) on. The days before are taken to have been alike.").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true) }
                } else { EmptyScene("Nothing was used", systemImage: look.symbol) }
            }
        }
        .named(Text(look.name))
        .follows(.cloudflare)
    }

    private struct Share: Identifiable {
        var id: Int
        var part: CloudflarePart
    }

    private func sums(_ meter: CloudflareMeter, _ bill: CloudflareBill) -> [(value: String, label: LocalizedStringResource)] {
        var sums: [(value: String, label: LocalizedStringResource)] = []
        if !meter.daily { sums.append((amount(meter.expected, meter.unit), "By \(bill.ends, format: .dateTime.day().month())")) }
        if let cost = meter.cost { sums.append((dollars(cost), "Costs extra")) }
        return sums
    }

    private func included(_ meter: CloudflareMeter) -> Text {
        meter.included == 0 ? Text("used so far") : meter.daily ? Text("used so far. \(amount(meter.included, meter.unit)) a day are included") : Text("of \(amount(meter.included, meter.unit)) that are included")
    }

    @ViewBuilder
    private func part(_ part: CloudflarePart, of meter: CloudflareMeter, _ look: ProductLook, _ told: Cloudflare) -> some View {
        let share = part.used / max(meter.used, .leastNonzeroMagnitude), worker = meter.product == "workers" ? told.workers?.first { $0.name == part.id } : nil
        let row = Row(title: part.name.isEmpty ? Text("No longer there") : Text(verbatim: part.name.split(separator: "/").last.map(String.init) ?? part.name), way: worker == nil ? .nowhere : .on) {
            if id == "ai" { TechIcon(name: part.name, symbol: look.symbol) } else { MeterRing(share: share, look: look, isBeyond: false) }
        } detail: { Text(verbatim: amount(part.used, meter.unit)).oneLine() } end: {
            if part.cost >= 0.01 { Text(verbatim: dollars(part.cost)) } else { Text(share, format: .percent.precision(.fractionLength(0))) }
        } under: {}
        if let worker { NavigationLink(value: Place.cloudflareWorker(worker.id)) { row }.buttonStyle(Pressable()) } else { row }
    }
}
