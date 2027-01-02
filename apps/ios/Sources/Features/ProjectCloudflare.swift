import MisotoComponents
import MisotoTheme
import SwiftUI

/// What a project has at Cloudflare: its Workers, each with its environment, its sites, and its part of what the plan includes. Nothing
/// where it has none. It is read by the page that it stands on.
struct ProjectCloudflare: View {
    var project: Project
    @Environment(AppModel.self) private var app

    private enum Own: Identifiable {
        case worker(CloudflareWorker), site(CloudflareSite)

        var id: String { switch self { case .worker(let it): "worker \(it.id)"; case .site(let it): "site \(it.id)" } }
        var standing: CloudflareStanding { switch self { case .worker(let it): it.standing; case .site(let it): it.standing } }
        var words: [String] { switch self { case .worker(let it): [it.name, it.environment]; case .site(let it): [it.name] } }
        /// What people use is before what is still tried.
        var rank: Int {
            if standing != .calm { return 0 }
            return switch self { case .worker(let it): it.environment == "production" ? 1 : 3; case .site: 2 }
        }
    }

    var body: some View {
        if let told = app.cloudflare.value {
            let own = (told.workers ?? []).filter { $0.project == project.name }.map(Own.worker) + (told.sites ?? []).filter { $0.project == project.name }.map(Own.site)
            if !own.isEmpty {
                let sorted = own.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element)
                VStack(alignment: .leading, spacing: Space.gap) {
                    ShortSection("Cloudflare", items: sorted, most: 4, texts: \.words) { each in
                        switch each {
                        case .worker(let it): CloudflareWorkerRow(worker: it, namesProject: false, at: app.cloudflare.at)
                        case .site(let it): CloudflareSiteRow(site: it, namesProject: false)
                        }
                    }
                    if let part = told.projects.first(where: { $0.name == project.name }) { ItsPart(part: part) }
                }
            }
        }
    }
}

/// What it uses of the plan and what it costs, in one line.
private struct ItsPart: View {
    var part: CloudflareProject
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        if !part.uses.isEmpty || part.cost >= 0.01 {
            FlowLine(spacing: 18) {
                ForEach(part.uses.prefix(3), id: \.meter) { use in
                    let look = ProductLook(meter: use.meter)
                    NavigationLink(value: Place.cloudflareMeter(use.account, use.meter)) {
                        HStack(spacing: 7) {
                            MeterRing(share: use.share, look: look, isBeyond: use.isBeyond, size: 24)
                            Text(look.name)
                            Text(use.share, format: .percent.precision(.fractionLength(0))).foregroundStyle(theme.ink)
                        }
                        .contentShape(.rect).accessibilityElement(children: .combine)
                    }
                    .buttonStyle(Pressable())
                }
                if part.cost >= 0.01 { Text("\(dollars(part.cost)) beyond the plan").frame(minHeight: 24) }
            }
            .font(.app(.footnote).monospacedDigit()).foregroundStyle(theme.secondaryInk).padding(.horizontal, Space.margin)
        }
    }
}
