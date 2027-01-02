import SwiftUI
import WidgetKit

@main
struct TouchstoneWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "needs-you", provider: Provider()) { GlanceView(glance: $0.glance, isOld: $0.isOld) }
            .configurationDisplayName("Needs you")
            .description("The projects that wait for you.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct Entry: TimelineEntry {
    var date: Date
    /// Nil before the app has read anything.
    var glance: Glance?
    /// Nobody has looked for a while, so that it may be otherwise by now.
    var isOld = false
}

/// The app says when there is something newer. Planned here is only that it grows old.
private struct Provider: TimelineProvider {
    private static let fresh: TimeInterval = 6 * 3600

    func placeholder(in context: Context) -> Entry { Entry(date: .now, glance: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, glance: context.isPreview ? .sample : last()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let glance = last(), end = (glance?.at ?? .distantFuture).addingTimeInterval(Self.fresh)
        var entries = [Entry(date: .now, glance: glance, isOld: end <= .now)]
        if glance != nil, end > .now { entries.append(Entry(date: end, glance: glance, isOld: true)) }
        completion(Timeline(entries: entries, policy: .never))
    }

    private func last() -> Glance? { SharedFolder.read("glance.json").flatMap { try? JSONDecoder().decode(Glance.self, from: $0) } }
}

extension Glance {
    fileprivate static let sample = Glance(
        at: .now, needing: 2, working: 1, unknown: 0,
        items: [
            Item(project: "lantern", words: String(localized: "Decide on #\("61")"), isCalm: true),
            Item(project: "harbour", words: String(localized: "\("CI") failed"), isCalm: false),
        ])
}
