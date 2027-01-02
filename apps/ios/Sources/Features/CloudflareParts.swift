import MisotoCharts
import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// How a product or a meter is called and what stands for it.
struct ProductLook {
    var name: LocalizedStringResource
    var symbol: String
    var tech = ""

    init(meter id: String) {
        switch id {
        case "workers-requests": (name, symbol, tech) = ("Workers requests", "arrow.left.arrow.right", "cloudflareworkers")
        case "workers-cpu": (name, symbol) = ("Workers CPU", "cpu")
        case "objects-requests": (name, symbol) = ("Durable Objects", "cube")
        case "containers-memory": (name, symbol) = ("Containers memory", "memorychip")
        case "containers-cpu": (name, symbol) = ("Containers CPU", "cpu")
        case "containers-disk": (name, symbol) = ("Containers disk", "internaldrive")
        case "d1-read": (name, symbol, tech) = ("D1 rows read", "cylinder.split.1x2", "sqlite")
        case "d1-written": (name, symbol, tech) = ("D1 rows written", "cylinder.split.1x2", "sqlite")
        case "d1-stored": (name, symbol, tech) = ("D1 storage", "cylinder.split.1x2", "sqlite")
        case "kv-read": (name, symbol) = ("KV reads", "key")
        case "kv-written": (name, symbol) = ("KV writes", "key")
        case "kv-stored": (name, symbol) = ("KV storage", "key")
        case "r2-stored": (name, symbol) = ("R2 storage", "externaldrive")
        case "r2-operations": (name, symbol) = ("R2 operations", "externaldrive")
        case "queues": (name, symbol) = ("Queues", "tray.full")
        case "ai": (name, symbol) = ("Workers AI", "sparkles")
        default: (name, symbol) = ("\(id)", "gauge")
        }
    }

    init(kind: CloudflareKind) {
        switch kind {
        case .r2: (name, symbol) = ("R2", "externaldrive")
        case .d1: (name, symbol, tech) = ("D1", "cylinder.split.1x2", "sqlite")
        case .kv: (name, symbol) = ("KV", "key")
        case .objects: (name, symbol) = ("Durable Objects", "cube")
        case .queue: (name, symbol) = ("Queue", "tray.full")
        case .service: (name, symbol, tech) = ("Worker", "arrow.left.arrow.right", "cloudflareworkers")
        case .variable: (name, symbol) = ("Variable", "textformat")
        case .other: (name, symbol) = ("Other", "puzzlepiece")
        }
    }

    /// A product in the chart of the days. The colour stays with it, whatever else is used.
    static func series(_ product: String) -> (name: String, colour: Color) {
        switch product {
        case "workers": ("Workers", Series.colours[0])
        case "r2": ("R2", Series.colours[2])
        case "containers": ("Containers", Series.colours[1])
        case "kv": ("KV", Series.colours[4])
        case "durable-objects": ("Durable Objects", Series.colours[3])
        default: (String(localized: "Others"), Series.rest)
        }
    }
}

/// How much of what is included is used, around the sign of what it is. Amber: it will be more than that.
struct MeterRing: View {
    /// Nil: nobody can say.
    var share: Double?
    var look: ProductLook
    var isBeyond: Bool
    var size: CGFloat = Space.icon
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        UsageRing(share: share, size: size, hue: isBeyond ? .amber : .blue, line: max(2, size / 11)).overlay {
            if let tech = Tech(look.tech) { TechMark(tech: tech, size: size * 0.4) } else { Image(systemName: look.symbol).font(.system(size: size * 0.34, weight: .medium)).foregroundStyle(theme.secondaryInk) }
        }
        .accessibilityHidden(true)
    }
}

extension MeterRing {
    init(_ meter: CloudflareMeter, size: CGFloat = Space.icon) { self.init(share: meter.share, look: ProductLook(meter: meter.id), isBeyond: (meter.share ?? 0) > 1, size: size) }
}

/// What was asked in each of the last hours, and how often in all of them.
struct HourLine: View {
    var line: [Double]
    var now: CloudflareCount?
    var hue: Hue

    var body: some View {
        HStack(spacing: 10) {
            if line.contains(where: { $0 > 0 }) {
                MisotoSparkline(line, area: nil, color: (hue == .gray ? .blue : hue).tint.ink, showsValue: false, showsExtremes: false, includesZero: true, isInteractive: false).frame(width: 56, height: 20).accessibilityHidden(true)
            }
            if let now { Text(verbatim: short(Int(now.requests))).font(.app(.subheadline).monospacedDigit()).contentTransition(.numericText()).frame(minWidth: 40, alignment: .trailing) }
        }
    }
}

extension CloudflareStanding {
    var hue: Hue {
        switch self {
        case .broken, .failing: .red
        case .worse, .noted: .amber
        case .calm: .gray
        }
    }
}

/// A Worker in a list: for whom it runs and since when, or what is wrong, and what it is asked.
struct CloudflareWorkerRow: View {
    var worker: CloudflareWorker
    var namesProject = true
    var at: Date

    var body: some View {
        NavigationLink(value: Place.cloudflareWorker(worker.id)) {
            Row(title: Text(verbatim: worker.name), way: .on) {
                if namesProject, !worker.project.isEmpty { TalkTile(name: worker.project) } else { TechIcon(name: "cloudflareworkers", symbol: "bolt") }
            } detail: {
                HStack(spacing: 6) {
                    Text(verbatim: worker.stage)
                    Text(verbatim: "·")
                    if let now = worker.now, worker.standing == .failing || worker.standing == .worse { Text("\(portion(now.rate)) fail").foregroundStyle(worker.standing.hue.words) } else { Text(verbatim: ago(worker.at, at: at)) }
                }
                .oneLine()
            } end: { HourLine(line: worker.line, now: worker.now, hue: worker.standing.hue) } under: {}
        }
        .buttonStyle(Pressable())
    }
}

extension CloudflareWorker {
    var stage: String { stageName(environment).capitalized }
}

/// A site in a list: the plan it is on, or what is wrong with it, and what it is asked.
struct CloudflareSiteRow: View {
    var site: CloudflareSite
    var namesProject = true

    var body: some View {
        NavigationLink(value: Place.cloudflareSite(site.id)) {
            Row(title: Text(verbatim: site.name), way: .on) {
                if namesProject, !site.project.isEmpty { TalkTile(name: site.project) } else { WorkIcon(symbol: "globe", tint: Hue.gray.tint, size: Space.icon) }
            } detail: {
                (site.worst?.foregroundStyle(site.standing.hue.words) ?? Text("Site · \(site.plan)")).oneLine()
            } end: { HourLine(line: site.line, now: site.now, hue: site.standing.hue) } under: {}
        }
        .buttonStyle(Pressable())
    }
}

extension CloudflareSite {
    /// What is most wrong with it, in a few words. Nil: nothing is.
    var worst: Text? {
        switch standing {
        case .broken: status == "active" ? Text("Its certificate is not valid") : Text("Does not lead to Cloudflare yet")
        case .failing: Text("\(portion(now?.rate ?? 0)) fail")
        case .worse: look?.certificateEnds.map { Text("Certificate ends \($0, format: .dateTime.day().month())") }
        case .noted: Text("A name leads nowhere")
        case .calm: nil
        }
    }
}

/// One of a few things, in words beside each other.
struct WordSwitch<Value: Hashable>: View {
    @Binding var selection: Value
    var choices: [(value: Value, name: LocalizedStringResource)]
    @Namespace private var space
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.value) { choice in
                let isChosen = choice.value == selection
                Button { withAnimation(Moves.choice) { selection = choice.value } } label: {
                    Text(choice.name).font(.app(.footnote, .medium)).foregroundStyle(isChosen ? theme.ink : theme.secondaryInk).lineLimit(1).fixedSize()
                        .padding(.horizontal, 9).frame(height: 26)
                        .background { if isChosen { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(theme.ink.opacity(0.08)).matchedGeometryEffect(id: "chosen", in: space) } }
                        .frame(minHeight: Ground.touch).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        // A word at the edge stands on the line, and only its ground reaches over it.
        .padding(.vertical, (26 - Ground.touch) / 2)
        .sensoryFeedback(.selection, trigger: selection)
        .accessibilityElement(children: .contain).accessibilityIdentifier("switch")
    }
}

/// Over which time the page of a Worker or a site looks back.
enum CloudflareSpan: CaseIterable {
    case day, week, month

    var name: LocalizedStringResource { switch self { case .day: "24 hours"; case .week: "7 days"; case .month: "30 days" } }
    static var choices: [(value: Self, name: LocalizedStringResource)] { allCases.map { ($0, $0.name) } }

    func points(hours: [CloudflarePoint], days: [CloudflarePoint]) -> [CloudflarePoint] {
        switch self { case .day: hours; case .week: days.suffix(7); case .month: days.suffix(30) }
    }

    /// Cloudflare counts days as they are in London, and the hours are those of the reader.
    func label(_ point: CloudflarePoint) -> String {
        if self == .day { return point.at.formatted(.dateTime.hour()) }
        return dayName(point.at)
    }
}

/// A day of Cloudflare's, from its date or its beginning.
func dayName(_ date: Date) -> String {
    var style = Date.FormatStyle.dateTime.month(.defaultDigits).day()
    style.timeZone = .gmt
    return date.formatted(style)
}

func dayName(_ text: String) -> String { (try? Date(text, strategy: Usage.dayStyle)).map { dayName($0) } ?? text }

/// A part of all answers, which matters even where it is small.
func portion(_ share: Double) -> String { share.formatted(.percent.precision(.fractionLength(share > 0 && share < 0.1 ? (share < 0.001 ? 2 : 1) : 0))) }

/// The time of a processor, from its microseconds.
func processorTime(_ microseconds: Double) -> String {
    let milliseconds = microseconds / 1000
    return milliseconds < 1000 ? "\(milliseconds.formatted(.number.precision(.significantDigits(1...3)))) ms" : "\((milliseconds / 1000).formatted(.number.precision(.significantDigits(1...3)))) s"
}

func dollars(_ amount: Double) -> String { amount.formatted(.currency(code: "USD").presentation(.narrow).precision(.fractionLength(2))) }

func bytes(_ number: Double) -> String { Int64(number).formatted(.byteCount(style: .decimal)) }

/// How much was used, as its meter counts it.
func amount(_ number: Double, _ unit: String) -> String {
    switch unit {
    case "bytes": bytes(number)
    case "ms": Duration.milliseconds(Int64(number)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
    case "requests", "rows": short(Int(number))
    case "GiB-hours": "\(short(Int(number))) GiB·h"
    case "GB-hours": "\(short(Int(number))) GB·h"
    case "vCPU-minutes": "\(short(Int(number))) vCPU·min"
    default: "\(short(Int(number))) \(unit)"
    }
}
