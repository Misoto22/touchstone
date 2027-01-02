import SwiftUI
import WidgetKit

struct GlanceView: View {
    var glance: Glance?
    var isOld = false
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let glance {
                switch family {
                case .accessoryInline: Label { summary(glance) } icon: { Image(systemName: "square.stack.3d.up") }
                case .accessoryCircular: circle(glance)
                case .accessoryRectangular: lines(glance)
                default: board(glance)
                }
            } else {
                Text("Open Touchstone once to begin.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .containerBackground(for: .widget) { Color("LaunchBackground") }
        .widgetURL(family == .systemMedium ? nil : glance?.items.first.flatMap { ProjectLink.url($0.project) })
    }

    private func summary(_ glance: Glance) -> Text {
        if isOld { return Text("No news since \(glance.at, format: .dateTime.weekday().hour().minute())") }
        if glance.needing > 0 { return Text("\(glance.needing) projects need you.") }
        return glance.unknown == 0 ? Text("All is quiet.") : Text("Not everything is known.")
    }

    private func circle(_ glance: Glance) -> some View {
        ZStack {
            AccessoryWidgetBackground()
            if isOld || glance.needing == 0 {
                Image(systemName: isOld ? "clock.badge.questionmark" : glance.unknown == 0 ? "checkmark" : "questionmark").font(.title2.weight(.semibold))
            } else {
                VStack(spacing: 0) {
                    Text(glance.needing, format: .number).font(.title2.weight(.semibold))
                    Image(systemName: "square.stack.3d.up").font(.caption2)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary(glance))
    }

    private func lines(_ glance: Glance) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            summary(glance).font(.headline)
            ForEach(glance.items.prefix(2)) { item in
                Text(verbatim: "\(item.project) · \(item.words)").font(.caption).lineLimit(1)
            }
            .privacySensitive()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func board(_ glance: Glance) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                if glance.needing > 0 { Text(glance.needing, format: .number).font(.title.weight(.bold)) }
                Group { if glance.needing > 0 { Text("Needs you") } else { summary(glance) } }.font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                if family == .systemMedium { time(glance) }
            }
            ForEach(glance.items.prefix(family == .systemMedium ? 3 : 2)) { item in
                if family == .systemMedium, let url = ProjectLink.url(item.project) {
                    Link(destination: url) { row(item) }
                } else {
                    row(item)
                }
            }
            .privacySensitive()
            Spacer(minLength: 0)
            if family == .systemSmall { time(glance) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// How old it is: between two looks of the app nothing here moves.
    private func time(_ glance: Glance) -> some View {
        (Calendar.current.isDateInToday(glance.at)
            ? Text("as of \(glance.at, format: .dateTime.hour().minute())") : Text("as of \(glance.at, format: .dateTime.month().day().hour().minute())"))
            .font(.caption2).foregroundStyle(isOld ? .orange : .secondary).lineLimit(1)
    }

    private func row(_ item: Glance.Item) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(item.isCalm ? .orange : .red).frame(width: 6, height: 6).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }.accessibilityHidden(true)
            if family == .systemMedium {
                Text(verbatim: item.project).font(.footnote.weight(.semibold)).lineLimit(1).layoutPriority(1)
                Text(verbatim: item.words).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: item.project).font(.footnote.weight(.semibold)).lineLimit(1)
                    Text(verbatim: item.words).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
