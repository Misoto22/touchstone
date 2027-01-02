import MisotoCharts
import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// What the models used: by day, by model and by project, in tokens or in what an API would ask for it.
struct UsagePage: View {
    @Environment(AppModel.self) private var app
    @State private var days = 7
    @State private var measure = UsageMeasure.tokens
    @State private var question = Question.provider

    /// What the figures below the days are divided by.
    private enum Question: CaseIterable {
        case provider, model, project, effort, cache

        var name: LocalizedStringResource {
            switch self {
            case .provider: "Provider"
            case .model: "Model"
            case .project: "Project"
            case .effort: "Effort"
            case .cache: "Cache"
            }
        }

        var symbol: String {
            switch self {
            case .provider: "building.2"
            case .model: "cpu"
            case .project: "square.stack.3d.up"
            case .effort: "brain"
            case .cache: "archivebox"
            }
        }
    }

    var body: some View {
        SidePages(selection: $question, choices: Question.allCases.map { .init(value: $0, name: $0.name, symbol: $0.symbol) }, refresh: read) { question in
            LoadedContent(loaded: app.usages[days] ?? Loaded()) { usage, _ in
                if usage.isEmpty {
                    EmptyScene("Nothing was used", systemImage: "chart.bar.xaxis", description: usage.isReading ? Text("The records are still being read.") : nil)
                } else {
                    UsageDays(usage: usage, measure: measure, side: question == .model ? .model : .provider, form: question == .model ? .areas : question == .project ? .tiles : .columns)
                    let total = usage.sums.total(measure)
                    switch question {
                    case .provider: UsageShares(title: "By provider", sums: usage.sums.of(.provider, by: measure), total: total, measure: measure, name: ProviderLook.name, colour: { ProviderLook($0).colour }) { ProviderIcon(id: $0.id, size: Ground.sign) }
                    case .model: UsageShares(title: "By model", sums: usage.sums.of(.model, by: measure), total: total, measure: measure, colour: usage.colour(of:)) { ProviderIcon(id: $0.provider, size: Ground.sign) }
                    case .project:
                        UsageShares(title: "By project", sums: usage.sums.of(.project, by: measure), total: total, measure: measure) { sum in
                            ProjectTile(name: sum.id.isEmpty ? "?" : sum.id, repositories: app.project(sum.id)?.repositories.map(\.repository) ?? [], size: Ground.sign)
                        }
                    case .effort: Efforts(efforts: usage.efforts)
                    case .cache: Kinds(usage: usage)
                    }
                }
            }
        }
        .named("Usage")
        .toolbar {
            // Not pages but how all of them count, and the sentence over the days says which it is.
            BarItem {
                Menu("What is counted", systemImage: "line.3.horizontal.decrease") {
                    Picker("Period", selection: $days) {
                        Text("7 days").tag(7)
                        Text("30 days").tag(30)
                    }
                    Picker("Measure", selection: $measure) {
                        Label("Tokens", systemImage: "number").tag(UsageMeasure.tokens)
                        Label("API cost", systemImage: "dollarsign").tag(UsageMeasure.cost)
                    }
                }
                .pickerStyle(.inline)
            }
        }
        .onChange(of: days) { Task { await read() } }
        .follows(.usage(days: days))
    }

    private func read() async { await app.readUsage(days: days) }
}

extension Usage {
    /// Models with a colour of their own, by tokens, so that a colour stays with its model when the measure changes.
    fileprivate var named: [String] {
        sums.models.prefix(Series.colours.count).map(\.id)
    }

    func colour(of model: String) -> Color { named.firstIndex(of: model).map { Series.colours[$0] } ?? Series.rest }
}

extension UsageMeasure {
    func words(_ amount: Double) -> String {
        self == .tokens ? short(Int(amount)) : amount.formatted(.currency(code: "USD").presentation(.narrow).precision(.fractionLength(amount < 100 ? 2 : 0)))
    }

    var format: ChartValueFormat { ChartValueFormat { words($0) } }
}

/// The days beside each other, each in its parts.
struct UsageDays: View {
    /// What is asked: how much on each day, how the parts shift over time, or who takes most of all of it.
    enum Form { case columns, areas, tiles }

    var usage: Usage
    var measure: UsageMeasure
    var side: UsageSide
    var form = Form.columns
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    private struct Part: Identifiable {
        var id: String
        var name: String
        var colour: Color
        var amount: Double
        var values: [Double]
    }

    var body: some View {
        let days = usage.sums.calendar, parts = parts
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: measure.words(usage.sums.total(measure))).font(.app(.figure)).foregroundStyle(theme.ink).contentTransition(.numericText())
                (measure == .tokens ? Text("tokens in \(usage.days) days") : Text("is what the APIs would charge for \(usage.days) days. Your subscriptions cover it: this was not paid."))
                    .font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
            }
            let series = parts.map { ChartSeries($0.name, values: $0.values, color: $0.colour) }, title = String(localized: "Usage by day")
            Group {
                switch form {
                case .columns: MisotoBarChart(categories: days.map(label), series: series, arrangement: .stacked, format: measure.format, height: 170, title: title)
                case .areas: MisotoLineChart(categories: days.map(label), series: series, area: .solid, stacked: true, format: measure.format, height: 170, title: title)
                case .tiles: projects
                }
            }
            .chartIdentity("\(usage.days) \(side) \(measure)")
        }
        .padding(Space.margin).card()
        if usage.isReading { Sign(Text("Older records are still being read"), "hourglass", .gray).font(.app(.footnote)) }
    }

    /// The eight that take most, and all others as one.
    private var projects: some View {
        let sums = usage.sums.of(.project, by: measure).filter { $0.amount(measure) > 0 }, rest = sums.dropFirst(8).reduce(0) { $0 + $1.amount(measure) }
        let named = sums.prefix(8).map { sum in
            MapTile(id: sum.id, title: sum.id.isEmpty ? Text("Elsewhere") : Text(verbatim: sum.id), detail: Text(verbatim: measure.words(sum.amount(measure))), amount: sum.amount(measure))
        }
        return TileMap(tiles: named + (rest > 0 ? [.init(id: "…", title: Text("Others"), detail: Text(verbatim: measure.words(rest)), amount: rest)] : [])) { tile in
            if let project = app.project(tile.id) { ProjectTile(project, size: 16) }
        }
    }

    private func label(_ day: String) -> String {
        (try? Date(day, strategy: Usage.dayStyle)).map { var style = Date.FormatStyle.dateTime.month(.defaultDigits).day(); style.timeZone = .gmt; return $0.formatted(style) } ?? day
    }

    private var parts: [Part] {
        let all = usage.sums.of(side), known = side == .model ? usage.named.count : all.count
        var parts = all.prefix(known).map { sum in
            side == .provider ? part([sum], ProviderLook.name(sum.id), ProviderLook(sum.id).colour) : part([sum], sum.id, usage.colour(of: sum.id))
        }
        if known < all.count { parts.append(part(all.dropFirst(known), String(localized: "Others"), Series.rest)) }
        return parts.filter { $0.amount > 0 }
    }

    private func part(_ sums: some Collection<UsageSum>, _ name: String, _ colour: Color) -> Part {
        let days = sums.map { $0.days(measure) }, values = usage.sums.calendar.indices.map { day in days.reduce(0) { $0 + $1[day] } }
        return Part(id: name, name: name, colour: colour, amount: values.reduce(0, +), values: values)
    }
}

struct UsageShares<Mark: View>: View {
    var title: LocalizedStringResource
    var sums: [UsageSum]
    var total: Double
    var measure: UsageMeasure
    var name: (String) -> String = { $0 }
    /// As in the chart above, where it is in it.
    var colour: (String) -> Color? = { _ in nil }
    @ViewBuilder var mark: (UsageSum) -> Mark

    var body: some View {
        ShortSection(title, items: sums, most: 5, inset: Ground.sign + Space.gap, texts: { [name($0.id)] }) { sum in
            let share = total > 0 ? sum.amount(measure) / total : 0
            Row(title: sum.id.isEmpty ? Text("Elsewhere") : Text(verbatim: name(sum.id)), minHeight: Ground.sign) {
                mark(sum)
            } detail: {
            } end: {
                if measure == .cost, sum.amount(measure) == 0, sum.tokens > 0 { Text("No price known").font(.app(.footnote)).foregroundStyle(Hue.gray.words) } else { Text(verbatim: measure.words(sum.amount(measure))).contentTransition(.numericText()) }
            } under: {
                ShareBar(share: share, hue: .blue, colour: colour(sum.id))
            }
        }
    }
}

/// What the tokens were: most of what a model reads it has read before, which costs a tenth.
private struct Kinds: View {
    var usage: Usage

    var body: some View {
        let sums = usage.sums
        VStack(alignment: .leading, spacing: Space.title) {
            SectionTitle(title: Text("Cache"), note: sums.cachedShare.map { Text("\($0.formatted(.percent.precision(.fractionLength(0)))) of the input was cached") })
            VStack(alignment: .leading, spacing: 16) {
                MisotoProportionStrip([
                    ChartDatum(String(localized: "Cache read"), Double(sums.cached), color: Series.colours[1]), ChartDatum(String(localized: "Cache write"), Double(sums.written), color: Series.colours[2]),
                    ChartDatum(String(localized: "Input"), Double(sums.fresh), color: Series.colours[0]), ChartDatum(String(localized: "Output"), Double(sums.out), color: Series.rest),
                ], format: UsageMeasure.tokens.format, title: String(localized: "Cache"))
            }
            .padding(Space.margin).card()
            Text("Prices of \(usage.asOf). Models without a known price are left out of the cost.").font(.app(.footnote)).foregroundStyle(Hue.gray.words)
        }
    }
}

/// How hard the models were asked to think: each model on a line, and how much it wrote at each effort.
private struct Efforts: View {
    var efforts: [UsageEffort]
    /// From little to much. What is not known here stands behind.
    private static let order = ["minimal", "low", "medium", "high", "xhigh", "max"]
    @Environment(\.misotoTheme) private var theme

    private struct Writer: Identifiable {
        var model: String
        var provider: String
        var out: [String: Int] = [:]
        var messages: [String: Int] = [:]
        var id: String { "\(provider) \(model)" }
    }

    var body: some View {
        let known = efforts.filter { !$0.effort.isEmpty }, writers = Array(writers(known).prefix(8))
        let levels = Set(known.map(\.effort)).sorted { (Self.order.firstIndex(of: $0) ?? 99, $0) < (Self.order.firstIndex(of: $1) ?? 99, $1) }
        let most = writers.flatMap(\.out.values).max() ?? 1
        if !writers.isEmpty {
            VStack(alignment: .leading, spacing: Space.title) {
                SectionTitle(title: Text("By effort"), note: Text("tokens written"))
                Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                    GridRow {
                        Color.clear.frame(width: 0, height: 0).gridColumnAlignment(.leading)
                        ForEach(levels, id: \.self) { Text(verbatim: $0).font(.app(.caption)).foregroundStyle(theme.secondaryInk).lineLimit(1).padding(.bottom, 4) }
                    }
                    ForEach(writers) { writer in
                        GridRow {
                            HStack(spacing: 8) {
                                ProviderIcon(id: writer.provider, size: 20)
                                Text(verbatim: writer.model).font(.app(.footnote, .medium)).foregroundStyle(theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .padding(.trailing, Space.gap)
                            ForEach(levels, id: \.self) { cell(writer, $0, most: most) }
                        }
                    }
                }
                .padding(Space.margin).card()
            }
        }
    }

    private func cell(_ writer: Writer, _ level: String, most: Int) -> some View {
        let out = writer.out[level] ?? 0, share = Double(out) / Double(max(most, 1)), shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return shape.fill(out > 0 ? Series.colours[2].opacity(0.12 + 0.38 * share) : theme.ink.opacity(0.03)).frame(maxWidth: .infinity).frame(height: 36)
            .overlay { if out > 0 { Text(verbatim: short(out)).font(.app(.footnote, .medium).monospacedDigit()).foregroundStyle(theme.ink).lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText()) } }
            .help(Text("\(writer.messages[level] ?? 0) messages"))
            .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: "\(writer.model), \(level)")).accessibilityValue(Text(verbatim: short(out)))
    }

    /// Who wrote most stands first.
    private func writers(_ efforts: [UsageEffort]) -> [Writer] {
        var found: [Writer] = []
        for effort in efforts {
            let at = found.firstIndex { $0.model == effort.model && $0.provider == effort.provider } ?? { found.append(Writer(model: effort.model, provider: effort.provider)); return found.count - 1 }()
            found[at].out[effort.effort, default: 0] += Int(effort.out)
            found[at].messages[effort.effort, default: 0] += Int(effort.messages)
        }
        return found.sorted { $0.out.values.reduce(0, +) > $1.out.values.reduce(0, +) }
    }
}
