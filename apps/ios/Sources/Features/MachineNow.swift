import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// What a machine says of itself, each with its mark, its colour, and from where on it is too much.
enum Measure: CaseIterable {
    case processor, graphics, memory, disk, heat, graphicsHeat, fans

    var name: LocalizedStringResource {
        switch self {
        case .processor: "CPU"
        case .graphics: "GPU"
        case .memory: "Memory"
        case .disk: "Disk"
        case .heat: "CPU heat"
        case .graphicsHeat: "GPU heat"
        case .fans: "Fans"
        }
    }

    var symbol: String {
        switch self {
        case .processor: "cpu"
        case .graphics: "square.3.layers.3d"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        case .heat, .graphicsHeat: "thermometer.medium"
        case .fans: "fan"
        }
    }

    private var own: Color {
        switch self {
        case .processor: Series.colours[2]
        case .graphics: Series.colours[3]
        case .memory: Series.colours[1]
        case .disk, .fans: Series.rest
        case .heat, .graphicsHeat: Series.colours[0]
        }
    }

    /// Where it turns amber, and where red. A processor may be busy; memory and disk fill up for good, and heat slows all down.
    private var limits: (amber: Double, red: Double)? {
        switch self {
        case .processor, .graphics: (0.9, 0.98)
        case .memory, .disk: (0.85, 0.95)
        case .heat: (85, 95)
        case .graphicsHeat: (80, 90)
        case .fans: nil
        }
    }

    /// Nil while all is well.
    func alarm(_ value: Double) -> Hue? { limits.flatMap { value >= $0.red ? .red : value >= $0.amber ? .amber : nil } }
    func colour(_ value: Double) -> Color { alarm(value)?.tint.ink ?? own }
}

/// How busy a machine is, how full, how warm, and what goes through its network, now and in the last half hour.
struct MachineNow: View {
    var machine: Machine
    var now: VitalsNow
    var past: [VitalsPast]
    /// About half an hour.
    private static let lately = 40

    var body: some View {
        let lately = past.suffix(Self.lately)
        RowSection("Now", note: lately.count > 1 ? Text("last 30 min") : nil, inset: 44 + Space.gap) {
            if let share = now.processor {
                MeasureRow(measure: .processor, share: share, detail: Text("\(machine.cores) cores")) { Spark(values: lately.compactMap(\.processor) + [share], colour: Measure.processor.colour(share)) }
            }
            if let share = now.graphics {
                MeasureRow(measure: .graphics, share: share, detail: machine.graphics.map { Text(verbatim: $0.name) }) { Spark(values: lately.compactMap(\.graphics) + [share], colour: Measure.graphics.colour(share)) }
            }
            if let share = now.memoryShare, let used = now.memory, let total = now.memoryTotal {
                MeasureRow(measure: .memory, share: share, detail: Text("\(size(used)) of \(size(total))")) { Filled(used: used, swap: now.swap ?? 0, total: total, colour: Measure.memory.colour(share)) }
            }
            if let share = now.diskShare, let used = now.disk, let total = now.diskTotal {
                MeasureRow(measure: .disk, share: share, detail: Text("\(size(total - used)) free")) { Filled(used: used, swap: 0, total: total, colour: Measure.disk.colour(share)) }
            }
        }
        if let received = now.received, let sent = now.sent { Traffic(received: lately.compactMap(\.received) + [received], sent: lately.compactMap(\.sent) + [sent]) }
        Warmth(now: now)
    }
}

/// One measure: its ring, what it is, how it was lately or how it divides, and its figure.
private struct MeasureRow<Picture: View>: View {
    var measure: Measure
    var share: Double
    var detail: Text?
    @ViewBuilder var picture: Picture
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: Space.gap) {
            Dial(share: share, colour: measure.colour(share), turn: 1, width: Ground.isTable ? 3.5 : 4.5) { Image(systemName: measure.symbol).font(.system(size: Ground.isTable ? 12 : 16, weight: .medium)).foregroundStyle(measure.colour(share)) }
                .frame(width: Ground.isTable ? Space.icon : 44, height: Ground.isTable ? Space.icon : 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(measure.name).font(.app(.callout, .semibold)).foregroundStyle(theme.ink)
                detail?.font(.app(.footnote).monospacedDigit()).foregroundStyle(theme.secondaryInk).contentTransition(.numericText())
            }
            .lineLimit(1).minimumScaleFactor(0.75).frame(width: 112, alignment: .leading)
            picture.frame(maxWidth: .infinity)
            Text(share, format: .percent.precision(.fractionLength(0))).font(.app(.callout, .semibold).monospacedDigit())
                .foregroundStyle(measure.alarm(share)?.words ?? theme.ink).contentTransition(.numericText(value: share)).frame(minWidth: 42, alignment: .trailing)
        }
        .padding(.horizontal, Space.margin).padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

/// An arc that fills, all round or open below, with something in its middle.
struct Dial<Middle: View>: View {
    var share: Double
    var colour: Color
    /// How much of the circle it takes.
    var turn: Double
    var width: CGFloat
    @ViewBuilder var middle: Middle
    @ReduceMotion private var reduceMotion

    var body: some View {
        let style = StrokeStyle(lineWidth: width, lineCap: .round)
        ZStack {
            Circle().trim(from: 0, to: turn).stroke(colour.opacity(0.18), style: style)
            Circle().trim(from: 0, to: turn * min(max(share, 0.01), 1)).stroke(colour, style: style).animation(reduceMotion ? nil : .smooth(duration: 1.2), value: share)
        }
        .rotationEffect(.degrees(90 + (1 - turn) * 180)).padding(width / 2)
        .overlay { middle }
    }
}

/// How a share was lately, without an axis: from nothing to all of it.
private struct Spark: View {
    var values: [Double]
    var colour: Color

    var body: some View {
        Canvas { page, size in
            guard values.count > 1 else { return }
            let points = values.enumerated().map { CGPoint(x: size.width * Double($0) / Double(values.count - 1), y: (size.height - 2) * (1 - min(max($1, 0), 1)) + 1) }
            var line = Path()
            line.addLines(points)
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            page.fill(area, with: .color(colour.opacity(0.14)))
            page.stroke(line, with: .color(colour), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
        }
        .frame(height: 34).accessibilityHidden(true)
    }
}

/// What is taken of a whole, and behind it what had to go to the disk.
private struct Filled: View {
    var used: Double
    var swap: Double
    var total: Double
    var colour: Color
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            GeometryReader { space in
                let whole = total + swap
                HStack(spacing: 2) {
                    colour.frame(width: space.size.width * used / whole)
                    colour.opacity(0.18)
                    if swap > 0 { Hue.amber.tint.ink.frame(width: max(space.size.width * swap / whole, 4)) }
                }
            }
            .frame(height: 8).clipShape(.capsule)
            if swap > 0 {
                Text("Swap \(size(swap))").font(.app(.caption2).monospacedDigit()).foregroundStyle(Hue.amber.words).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }
}

/// What came in above the line and what went out below it, on one scale.
private struct Traffic: View {
    var received: [Double]
    var sent: [Double]
    @Environment(\.misotoTheme) private var theme
    private static let down = Series.colours[2], up = Series.colours[1]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.title) {
            SectionTitle(title: Text("Network"), note: Text("last 30 min"))
            HStack(spacing: Space.margin) {
                VStack(alignment: .leading, spacing: 14) {
                    figure("Download", "arrow.down", received.last ?? 0, Self.down)
                    figure("Upload", "arrow.up", sent.last ?? 0, Self.up)
                }
                .frame(width: 112, alignment: .leading)
                chart.frame(height: 88)
            }
            .padding(Space.margin).card()
        }
    }

    private func figure(_ name: LocalizedStringResource, _ symbol: String, _ amount: Double, _ colour: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Label { Text(name) } icon: { Image(systemName: symbol).imageScale(.small).fontWeight(.bold).foregroundStyle(colour) }.labelIconToTitleSpacing(4)
                .font(.app(.caption)).foregroundStyle(theme.secondaryInk)
            Text(verbatim: speed(amount)).font(.app(.callout, .semibold).monospacedDigit()).foregroundStyle(theme.ink).contentTransition(.numericText())
        }
        .lineLimit(1).minimumScaleFactor(0.75).accessibilityElement(children: .combine)
    }

    private var chart: some View {
        Canvas { [received, sent, hairline = theme.colors.tertiaryInk] page, size in
            let most = max((received + sent).max() ?? 1, 1)
            // As much room for each as it needs of the one scale, so that the line is not always in the middle.
            let above = (received.max() ?? 0) / most, below = (sent.max() ?? 0) / most
            let middle = size.height * max(0.2, min(0.8, above / max(above + below, 0.001))), unit = min(middle / max(above, 0.001), (size.height - middle) / max(below, 0.001))
            for (values, colour, sign) in [(received, Self.down, -1.0), (sent, Self.up, 1.0)] where values.count > 1 {
                var line = Path()
                line.addLines(values.enumerated().map { CGPoint(x: size.width * Double($0) / Double(values.count - 1), y: middle + sign * (1 + unit * 0.96 * $1 / most)) })
                var area = line
                area.addLine(to: CGPoint(x: size.width, y: middle))
                area.addLine(to: CGPoint(x: 0, y: middle))
                page.fill(area, with: .color(colour.opacity(0.22)))
                page.stroke(line, with: .color(colour), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
            }
            page.fill(Path(CGRect(x: 0, y: middle - 0.5, width: size.width, height: 1)), with: .color(hairline.opacity(0.5)))
        }
        .accessibilityHidden(true)
    }
}

/// Heat and fans on scales that end where they do, and the figures that have none.
private struct Warmth: View {
    var now: VitalsNow
    @Environment(\.misotoTheme) private var theme
    /// Where processors switch themselves off, and about as fast as fans of this size turn.
    private static let hottest = 110.0, coolest = 20.0, fastest = 6000.0

    private struct Scale: Identifiable {
        var measure: Measure
        var value: Double
        var share: Double
        var words: String
        var unit: String
        var id: String { measure.name.key }
    }

    var body: some View {
        let scales = scales, figures = figures
        if !scales.isEmpty || !figures.isEmpty {
            VStack(alignment: .leading, spacing: Space.title) {
                SectionTitle(title: Text("Heat and power"), note: slowed)
                VStack(spacing: Space.margin) {
                    if !scales.isEmpty {
                        HStack(alignment: .top, spacing: Space.gap) {
                            ForEach(scales) { scale in
                                VStack(spacing: 2) {
                                    Dial(share: scale.share, colour: scale.measure.colour(scale.value), turn: 0.7, width: 6) {
                                        VStack(spacing: -1) {
                                            Text(verbatim: scale.words).font(.app(.callout, .semibold, most: 1.2).monospacedDigit()).foregroundStyle(scale.measure.alarm(scale.value)?.words ?? theme.ink).contentTransition(.numericText())
                                            Text(verbatim: scale.unit).font(.app(.caption2, most: 1.2)).foregroundStyle(theme.secondaryInk)
                                        }
                                    }
                                    .frame(width: 72, height: 72)
                                    Label { Text(scale.measure.name) } icon: { Image(systemName: scale.measure.symbol).imageScale(.small).foregroundStyle(scale.measure.colour(scale.value)) }.labelIconToTitleSpacing(3)
                                        .font(.app(.footnote, .medium)).foregroundStyle(theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                                }
                                .frame(maxWidth: .infinity).accessibilityElement(children: .combine)
                            }
                        }
                    }
                    if !figures.isEmpty { Figures(items: figures) }
                }
                .padding(Space.margin).card()
            }
        }
    }

    private var scales: [Scale] {
        func heat(_ measure: Measure, _ value: Double?) -> Scale? {
            value.map { Scale(measure: measure, value: $0, share: ($0 - Self.coolest) / (Self.hottest - Self.coolest), words: "\(Int($0))°", unit: "C") }
        }
        let fans = now.fans.flatMap { $0.isEmpty ? nil : $0.reduce(0, +) / Double($0.count) }
        let turning = fans.map { Scale(measure: .fans, value: $0, share: $0 / Self.fastest, words: Int($0).formatted(), unit: "rpm") }
        return [heat(.heat, now.celsius), heat(.graphicsHeat, now.graphicsCelsius), turning].compactMap(\.self)
    }

    private var figures: [(value: String, label: LocalizedStringResource)] {
        var all: [(String, LocalizedStringResource)] = []
        if let watts = now.watts { all.append(("\(Int(watts)) W", "Power")) }
        if let battery = now.battery { all.append((battery.formatted(.percent.precision(.fractionLength(0))), charged)) }
        if let bandwidth = now.bandwidth { all.append(("\(bandwidth.formatted(.number.precision(.fractionLength(0)))) GB/s", "Memory bandwidth")) }
        return all
    }

    /// A battery that stops at 80 % is well, and is to look so.
    private var charged: LocalizedStringResource {
        switch now.charge {
        case "charging": "Battery, charging"
        case "held": "Battery, plugged in and held there"
        case "full": "Battery, full"
        case "used": "On battery"
        default: "Battery"
        }
    }

    private var slowed: Text? {
        switch now.thermal {
        case "fair": Text("Warm").foregroundStyle(Hue.amber.words)
        case "serious", "critical": Text("Slowed by heat").foregroundStyle(Hue.red.words)
        default: nil
        }
    }
}
