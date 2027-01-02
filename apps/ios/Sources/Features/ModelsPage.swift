import MisotoComponents
import MisotoTheme
import SwiftUI

/// Which models work in each project.
struct ModelsPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Page(name: Text("Models"), refresh: read) {
            LocalLine().rows()
            LoadedContent(loaded: app.providers) { providers, _ in
                if app.projects.value == nil { Pending(trouble: app.projects.trouble) } else {
                    let places = (app.projects.value ?? []).flatMap(\.repositories).filter { $0.models != nil }
                    if places.isEmpty { EmptyScene("No project has agents yet", systemImage: "person.2") }
                    ShortSection("Who works where", items: places, most: 8, texts: { [$0.name] }) { place in
                        NavigationLink(value: Place.staff(place.repository)) { StaffRow(place: place, providers: providers) }.buttonStyle(Pressable())
                    }
                }
            }
        }
        .named("Models")
        .follows(.providers, .projects, .locals, .studios)
    }

    private func read() async { await app.renew(.providers, .projects) }
}

extension Provider {
    /// Every machine has said that it is not there.
    var isNowhere: Bool { environments.map { !$0.isEmpty && $0.allSatisfy { $0.isInstalled == false } } ?? false }
}

/// Which models are whose, in charts and in words.
struct ProviderLook {
    var colour: Color

    init(_ id: String) {
        switch id {
        case "claude": colour = Series.colours[0]
        case "codex": colour = Series.colours[1]
        case "gemini": colour = Series.colours[2]
        case "grok": colour = Series.colours[3]
        default: colour = Series.rest
        }
    }

    /// As people say it, where the service was not asked.
    static func name(_ id: String) -> String {
        switch id {
        case "claude": "Claude"
        case "codex": "ChatGPT"
        case "gemini": "Gemini"
        case "grok": "Grok"
        case "local": String(localized: "Local")
        case "other": String(localized: "Other")
        default: id
        }
    }
}

struct ProviderIcon: View {
    var id: String
    var size: CGFloat = Space.icon

    var body: some View { TechIcon(name: id, symbol: "cpu", size: size) }
}

struct WindowLine: View {
    var window: ProviderWindow
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            UsageRing(share: window.used, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(window.title).font(.app(.subheadline)).foregroundStyle(theme.ink)
                if let resets = window.resets, resets > .now {
                    Text("Resets \(resets, format: .relative(presentation: .named, unitsStyle: .wide)), \(resets, format: .dateTime.weekday(.abbreviated).hour().minute())").font(.app(.caption)).foregroundStyle(theme.secondaryInk)
                }
            }
            Spacer(minLength: 8)
            Text(window.used, format: .percent.precision(.fractionLength(0))).font(.app(.subheadline, .semibold)).monospacedDigit().foregroundStyle(theme.ink).contentTransition(.numericText(value: window.used))
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// A repository, and the models that work in it.
private struct StaffRow: View {
    var place: Repository
    var providers: [Provider]

    var body: some View {
        Row(title: Text(verbatim: place.name), way: .on, endsInControl: true) {
            ProjectTile(place)
        } detail: {
            if let author = place.models?.author { Text("Author: \(author.title(in: providers))").oneLine() }
        } end: {
            HStack(spacing: -6) { ForEach(used, id: \.self) { ProviderIcon(id: $0, size: 26) } }
        } under: {
        }
    }

    /// Each once.
    private var used: [String] { Staff.Role.allCases.compactMap { place.models?[$0]?.provider }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
}

extension Choice {
    /// The model as its provider calls it.
    func title(in providers: [Provider]) -> String {
        let provider = providers.first { $0.id == self.provider }
        let model = name.isEmpty ? nil : provider?.models.first { $0.name == name }?.title ?? name
        return [model ?? provider?.name ?? ProviderLook.name(self.provider), effort].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
