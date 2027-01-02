import MisotoCharts
import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// One site: what it is asked, how much of that never reaches its server, and whether its names and its certificate are in order.
struct CloudflareSitePage: View {
    var id: String
    @Environment(AppModel.self) private var app

    var body: some View {
        let more = app.cloudflareSites[id] ?? Loaded()
        Page(refresh: { await app.readCloudflareSite(id) }) {
            LoadedContent(loaded: app.cloudflare) { told, _ in
                if let site = told.sites?.first(where: { $0.id == id }) {
                    Head(title: Text(verbatim: site.name), detail: Text(verbatim: [site.project, site.plan].filter { !$0.isEmpty }.joined(separator: " · "))) { if site.project.isEmpty { WorkIcon(symbol: "globe", tint: Hue.gray.tint, size: 56) } else { TalkTile(name: site.project, size: 56) } }
                    if let visits = more.value { if !visits.days.isEmpty { Visits(more: visits) } } else { Pending(trouble: more.trouble, minHeight: 220) }
                    RowSection("In order") {
                        if site.status == "active" { point("Leads to Cloudflare", .green) } else { point("Does not lead to Cloudflare yet", .red, Text("Its domain has to name the servers of Cloudflare")) }
                        if let look = site.look {
                            if !look.certificateProblem.isEmpty { point("Its certificate is not valid", .red, Text(verbatim: look.certificateProblem)) } else if let ends = look.certificateEnds {
                                point("Certificate", told.alerts.contains { $0.kind == .certificateEnds && $0.target == id } ? .amber : .green, Text("Ends \(ends, format: .dateTime.day().month().year())"))
                            }
                            ForEach(look.dangling, id: \.self) { point("A name leads nowhere", .amber, Text(verbatim: $0)) }
                        }
                    }
                    if site.status == "active" {
                        Act("Clear its cache", symbol: "arrow.clockwise", question: "Clear everything Cloudflare keeps of \(site.name)? The next visitors wait for its server.") { try await app.command(.purgeSite(id: site.id)) }.buttonStyle(.quiet)
                    }
                } else { EmptyScene("This site is no longer there", systemImage: "globe") }
            }
        }
        .named("Site")
        .follows(.cloudflare, .cloudflareSite(id: id))
    }

    private func point(_ title: LocalizedStringResource, _ hue: Hue, _ words: Text? = nil) -> some View {
        Row(title: Text(title)) { WorkIcon(symbol: hue == .green ? "checkmark.circle" : "exclamationmark.triangle", tint: hue.tint, size: Space.icon) } detail: { words?.oneLine() } end: {} under: {}
    }
}

private struct Visits: View {
    var more: CloudflareSiteMore
    @State private var span = CloudflareSpan.day
    @State private var measure = Measured.requests

    private enum Measured { case requests, bytes }

    var body: some View {
        let points = span.points(hours: more.hours, days: more.days), all = points.reduce(0) { $0 + $1.requests }
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                WordSwitch(selection: $measure, choices: [(.requests, "Requests"), (.bytes, "Traffic")])
                Spacer(minLength: 8)
                WordSwitch(selection: $span, choices: CloudflareSpan.choices)
            }
            .padding(.horizontal, -9)
            Figures(items: [
                (short(Int(all)), "Requests"), (portion(all > 0 ? points.reduce(0) { $0 + $1.edge } / all : 0), "Without its server"), (portion(all > 0 ? points.reduce(0) { $0 + $1.errors } / all : 0), "Failed"), (short(Int(points.reduce(0) { $0 + $1.stopped })), "Blocked"),
            ])
            let isBytes = measure == .bytes
            MisotoBarChart(
                categories: points.map(span.label),
                series: isBytes
                    ? [ChartSeries(String(localized: "Traffic"), values: points.map(\.bytes), color: Series.colours[1])]
                    : [
                        ChartSeries(String(localized: "Without its server"), values: points.map { min($0.edge, $0.requests - $0.errors) }, color: Series.colours[1]),
                        ChartSeries(String(localized: "By its server"), values: points.map { max($0.requests - $0.errors - $0.edge, 0) }, color: Series.colours[2]), ChartSeries(String(localized: "Failed"), values: points.map(\.errors), color: Hue.red.tint.ink),
                    ], arrangement: .stacked, format: isBytes ? ChartValueFormat { bytes($0) } : ChartValueFormat { short(Int($0)) }, height: 130, title: isBytes ? String(localized: "Traffic") : String(localized: "Requests")
            )
            .chartIdentity("\(span) \(measure)")
        }
        .padding(Space.margin).card()
    }
}
