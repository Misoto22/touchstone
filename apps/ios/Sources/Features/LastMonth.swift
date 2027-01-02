import MisotoComponents
import MisotoTheme
import SwiftUI

/// What came out in the last month, on one line from then to now: versions above it, and deployments on it.
struct LastMonth: View {
    var project: Project
    var places: [Deployed]
    var at: Date
    @Environment(\.misotoTheme) private var theme
    private static let days = 30.0

    private struct Event: Identifiable {
        var id: String
        /// Empty for a deployment.
        var version = ""
        var hue: Hue
        var at: Date
        /// From then to now.
        var share: Double
    }

    private var events: [Event] {
        let versions = project.repositories.flatMap { place in (place.development?.releases ?? []).map { Event(id: "\(place.repository) \($0.version)", version: $0.version, hue: .blue, at: $0.published, share: share($0.published)) } }
        return (versions + places.map { Event(id: $0.id, hue: $0.state == .failed ? .red : .green, at: $0.at, share: share($0.at)) }).filter { $0.share >= 0 }.sorted { $0.at < $1.at }
    }

    private func share(_ date: Date) -> Double { min(1, 1 - at.timeIntervalSince(date) / (Self.days * 86_400)) }

    var body: some View {
        let events = events
        if events.count > 1 {
            NavigationLink(value: Place.list(.releases, project: project.name)) {
                VStack(alignment: .leading, spacing: 8) {
                    GeometryReader { room in line(events, width: room.size.width) }.frame(height: 38)
                    HStack(spacing: 14) {
                        key(.blue, Text("Releases")); key(.green, Text("Deployments"))
                        Spacer(minLength: 0)
                        Text("last \(Int(Self.days)) days")
                    }
                    .font(.app(.caption)).foregroundStyle(theme.secondaryInk).lineLimit(1)
                }
                .padding(.top, 6).contentShape(.rect)
            }
            .buttonStyle(Pressable())
            .accessibilityElement(children: .ignore).accessibilityLabel(Text("\(events.count { !$0.version.isEmpty }) releases, \(events.count { $0.version.isEmpty }) deployments")).accessibilityAddTraits(.isButton)
        }
    }

    private func line(_ events: [Event], width: CGFloat) -> some View {
        let room = width - 12, named = labelled(events, room: room)
        return ZStack(alignment: .topLeading) {
            Capsule().fill(theme.hairline).frame(height: 2).offset(y: 30)
            ForEach(events) { event in
                let x = room * event.share
                Circle().fill(event.hue.tint.ink).frame(width: 12, height: 12).overlay { Circle().strokeBorder(theme.colors.surface, lineWidth: 1.5) }.offset(x: x, y: 25).zIndex(event.version.isEmpty ? 0 : 1)
                if named.contains(event.id) {
                    Text(verbatim: event.version).font(.app(.caption, .medium).monospacedDigit()).foregroundStyle(theme.ink).lineLimit(1).fixedSize()
                        .frame(width: 60, alignment: x < 24 ? .leading : x > room - 24 ? .trailing : .center).offset(x: x < 24 ? 0 : x > room - 24 ? width - 60 : x - 24)
                }
            }
        }
    }

    /// Those with room for their words, the newest first.
    private func labelled(_ events: [Event], room: CGFloat) -> Set<String> {
        var last = CGFloat.infinity, found: Set<String> = []
        for event in events.reversed() where !event.version.isEmpty && last - room * event.share > 62 { (last, _) = (room * event.share, found.insert(event.id)) }
        return found
    }

    private func key(_ hue: Hue, _ words: Text) -> some View { HStack(spacing: 5) { Circle().fill(hue.tint.ink).frame(width: 7, height: 7); words } }
}
