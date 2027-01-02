import MisotoCharts
import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// How a machine was over the last hours, one question at a time. Only what it tells can be asked.
struct History: View {
    var past: [VitalsPast]
    @State private var choice = Question.processor

    private enum Question: CaseIterable {
        case processor, memory, graphics, celsius, network

        var title: LocalizedStringResource {
            switch self {
            case .processor: "CPU"
            case .memory: "Memory"
            case .graphics: "GPU"
            case .celsius: "Heat"
            case .network: "Network"
            }
        }

        var symbol: String {
            switch self {
            case .processor: Measure.processor.symbol
            case .memory: Measure.memory.symbol
            case .graphics: Measure.graphics.symbol
            case .celsius: Measure.heat.symbol
            case .network: "network"
            }
        }

        /// As the same thing has it in the picture of this moment.
        var colour: Color {
            switch self {
            case .processor, .network: Series.colours[2]
            case .memory: Series.colours[1]
            case .graphics: Series.colours[3]
            case .celsius: Series.colours[0]
            }
        }
    }

    var body: some View {
        let known = Question.allCases.filter { question in past.contains { value(question, $0) != nil } }
        if let first = known.first {
            let question = known.contains(choice) ? choice : first
            VStack(alignment: .leading, spacing: Space.title) {
                HStack(alignment: .firstTextBaseline, spacing: Space.gap) {
                    SectionTitle(title: Text("Over time"), note: span)
                    if known.count > 1 { ask(question, of: known) }
                }
                chart(question).id(question).padding(Space.margin).card()
            }
        }
    }

    /// A menu and no switch: a finger that goes sideways here reads the chart.
    private func ask(_ question: Question, of known: [Question]) -> some View {
        Menu {
            Picker("Measure", selection: Binding { question } set: { choice = $0 }) {
                ForEach(known, id: \.self) { each in Label { Text(each.title) } icon: { Image(systemName: each.symbol) }.tag(each) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: question.symbol).imageScale(.small).foregroundStyle(question.colour)
                Text(question.title)
                Image(systemName: "chevron.up.chevron.down").font(.app(.caption2))
            }
            .font(.app(.footnote, .semibold)).frame(minHeight: 44).contentShape(.rect)
        }
        .frame(height: 24)
    }

    private var span: Text? {
        guard let first = past.first, let last = past.last else { return nil }
        return Text("last \(Duration.seconds(last.at.timeIntervalSince(first.at)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 1)))")
    }

    @ViewBuilder
    private func chart(_ question: Question) -> some View {
        let times = past.map { $0.at.formatted(.dateTime.hour().minute()) }, colour = question.colour
        switch question {
        case .network:
            MisotoLineChart(
                categories: times,
                series: [
                    ChartSeries(String(localized: "Download"), readings: past.map(\.received), color: Series.colours[2]),
                    ChartSeries(String(localized: "Upload"), readings: past.map(\.sent), color: Series.colours[1]),
                ], format: ChartValueFormat { speed($0) }, height: 150, title: String(localized: question.title))
        case .celsius:
            MisotoLineChart(
                categories: times, series: [ChartSeries(String(localized: question.title), readings: past.map(\.celsius), color: colour)], includesZero: false,
                format: ChartValueFormat { "\(Int($0))°" }, height: 150, title: String(localized: question.title))
        default:
            MisotoLineChart(
                categories: times, series: [ChartSeries(String(localized: question.title), readings: past.map { value(question, $0) }, color: colour)], area: .gradient,
                format: .percent, height: 150, title: String(localized: question.title))
        }
    }

    private func value(_ question: Question, _ one: VitalsPast) -> Double? {
        switch question {
        case .processor: one.processor
        case .memory: one.memory
        case .graphics: one.graphics
        case .celsius: one.celsius
        case .network: one.received
        }
    }
}
