import MisotoComponents
import MisotoTheme
import SwiftUI

/// Which runner takes which jobs, of every repository in one table. What is chosen waits until all of it is changed at once.
struct RunnerRoutes: View {
    var runners: Runners
    @State private var wanted: [Cell: String?] = [:]
    @State private var words = ""
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    private struct Cell: Hashable { var repository: String, name: String }

    var body: some View {
        let places = runners.repositories.sorted { ($0.isMonitored ? 0 : 1, $0.name.lowercased()) < ($1.isMonitored ? 0 : 1, $1.name.lowercased()) }
        let jobs = places.flatMap(\.routes).map(\.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.sorted()
        let shown = places.filter { words.isEmpty || [$0.repository].match(words) }
        VStack(alignment: .leading, spacing: Space.title) {
            SectionTitle(title: Text("Who runs which jobs"), note: Text("\(places.count) repositories"))
            if places.count > 10 { TextField("Search", text: $words).seeking() }
            VStack(spacing: 0) {
                if places.count > 1, words.isEmpty {
                    line(Text("All repositories"), nil, jobs) { all($0, places) }
                    Between()
                }
                ForEach(shown, id: \.repository) { place in
                    if place.repository != shown.first?.repository { Between() }
                    line(Text(verbatim: place.name), place, jobs) { name in place.routes.first { $0.name == name }.map { one($0, place) } }
                }
            }
            .rows()
            if !wanted.isEmpty { changes.transition(.opacity.combined(with: .offset(y: 8))) }
        }
        .animation(Moves.room, value: wanted.count)
    }

    private var changes: some View {
        let words: LocalizedStringResource = "It becomes a pull request in \(runners.repository), and is merged and brought to GitHub once its check passes."
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(wanted.count) changes").font(.app(.subheadline, .medium)).foregroundStyle(theme.ink).contentTransition(.numericText())
            Spacer(minLength: 8)
            Button("Discard") { wanted = [:] }.buttonStyle(.quiet)
            Act("Change it", symbol: "checkmark", question: words) {
                try await app.command(.changeRunners(change: RunnersChange(routes: wanted.map { RunnersChangeRoute(repository: $0.key.repository, name: $0.key.name, value: $0.value) })))
                wanted = [:]
            }
            .buttonStyle(.prominent)
        }
        .padding(.top, 8)
    }

    /// A repository with a choice for each kind of its jobs: beside it, in two columns that are the same for all, or below it on a phone. Only the
    /// kinds that it has are there, since few have more than one or two of the many.
    private func line(_ name: Text, _ place: RunnersPlace?, _ jobs: [String], choice: @escaping (String) -> RunnerChoice?) -> some View {
        let head = HStack(spacing: 12) {
            if let place { TalkTile(name: place.name, size: 28) } else { WorkIcon(symbol: "square.stack.3d.up", tint: Hue.gray.tint, size: 28) }
            VStack(alignment: .leading, spacing: 1) {
                name.font(.app(.subheadline, .medium)).foregroundStyle(theme.ink).lineLimit(1)
                if let place, place.routes.contains(where: \.differs) { Sign(Text("GitHub says something else"), "arrow.left.arrow.right", .amber).font(.app(.caption)) }
            }
        }
        return Group {
            if Ground.isTable {
                let own = jobs.compactMap { job in choice(job).map { (name: job, choice: $0) } }
                HStack(alignment: .top, spacing: 16) {
                    head.frame(height: 40).frame(width: 190, alignment: .leading)
                    VStack(spacing: 10) {
                        ForEach(Array(stride(from: 0, to: own.count, by: 2)), id: \.self) { at in
                            HStack(spacing: 16) {
                                ForEach(at ..< at + 2, id: \.self) { at in
                                    VStack(alignment: .leading, spacing: 0) {
                                        if at < own.count {
                                            Text(Self.name(own[at].name)).font(.app(.caption)).foregroundStyle(theme.secondaryInk).lineLimit(1).accessibilityHidden(true)
                                            own[at].choice.padding(.leading, -8)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, Space.margin).padding(.vertical, 12)
                .overlay(alignment: .bottom) { Rectangle().fill(theme.hairline).frame(height: 1).padding(.horizontal, Space.margin) }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    head
                    ForEach(jobs, id: \.self) { job in choice(job)?.named(Self.name(job)) }.padding(.leading, 32)
                }
                .padding(.horizontal, Space.margin).padding(.vertical, 12)
            }
        }
        .disabled(!runners.canChange.routes)
    }

    private func now(_ route: RunnersRoute, _ place: RunnersPlace) -> String? { wanted[.init(repository: place.repository, name: route.name)] ?? route.value }

    private func want(_ value: String?, _ route: RunnersRoute, _ place: RunnersPlace) { wanted[.init(repository: place.repository, name: route.name)] = value == route.value ? nil : .some(value) }

    private func one(_ route: RunnersRoute, _ place: RunnersPlace) -> RunnerChoice {
        RunnerChoice(
            hosts: runners.hosts, options: place.options, value: now(route, place), isChanged: wanted[.init(repository: place.repository, name: route.name)] != nil, name: Self.name(route.name), live: route.differs ? route.live ?? "GitHub" : nil
        ) { want($0, route, place) }
    }

    /// The same for all that have such jobs, of what each of them can use.
    private func all(_ job: String, _ places: [RunnersPlace]) -> RunnerChoice? {
        let with = places.compactMap { place in place.routes.first { $0.name == job }.map { (place, $0) } }
        guard with.count > 1, let first = with.first else { return nil }
        let options = first.0.options.filter { option in with.allSatisfy { $0.0.options.contains { $0.value == option.value } } }, values = Set(with.map { now($0.1, $0.0) })
        return RunnerChoice(hosts: runners.hosts, options: options, value: values.count == 1 ? values.first ?? nil : nil, isMixed: values.count > 1, name: Self.name(job)) { value in for (place, route) in with { want(value, route, place) } }
    }

    /// `CI_RUNNER_LINUX_CONTROL` is `Linux control`.
    private static func name(_ variable: String) -> String {
        let words = variable.replacing("CI_RUNNER_", with: "").replacing("_", with: " ").lowercased()
        return (words.prefix(1).uppercased() + words.dropFirst()).replacing("Macos", with: "macOS")
    }
}

/// The runner of some jobs, and the menu with the others.
private struct RunnerChoice: View {
    var hosts: [RunnersHost]
    var options: [RunnersOption]
    /// Nil: a machine of GitHub.
    var value: String?
    var isMixed = false
    var isChanged = false
    var name: String
    /// What GitHub has now, where that is something else.
    var live: String?
    /// Where no head of a column says it.
    var title: String?
    var choose: (String?) -> Void = { _ in }
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Menu {
            Picker(selection: Binding { isMixed ? "-" : value ?? "" } set: { choose($0.isEmpty ? nil : $0) }) {
                Label { Text(verbatim: "GitHub") } icon: { Image(systemName: "cloud") }.tag("")
                ForEach(options, id: \.value) { option in Label { Text(verbatim: option.value == option.host ? option.value : "\(option.value) · \(option.host)") } icon: { Image(systemName: "server.rack") }.tag(option.value) }
            } label: { Text(verbatim: name) }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                if let title {
                    Text(verbatim: title).foregroundStyle(theme.secondaryInk)
                    Spacer(minLength: 8)
                }
                if !isMixed, let tech = Tech(tech) { TechMark(tech: tech, size: 15) }
                (isMixed ? Text("Mixed") : Text(verbatim: value ?? "GitHub")).foregroundStyle(isChanged ? theme.accent : isMixed ? theme.secondaryInk : theme.ink).fontWeight(isChanged ? .semibold : .regular).lineLimit(1).contentTransition(.opacity)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(theme.secondaryInk)
                if live != nil { Circle().fill(Hue.amber.tint.ink).frame(width: 6, height: 6) }
            }
            .font(.app(.footnote)).padding(.horizontal, 8).frame(minHeight: Ground.isTable ? 24 : Ground.touch).contentShape(.rect).background(theme.ink.opacity(isChanged ? 0.06 : 0), in: .rect(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain).help(live.map { Text("GitHub has \($0)") } ?? Text(verbatim: "")).accessibilityLabel(Text(verbatim: name)).accessibilityValue(isMixed ? Text("Mixed") : Text(verbatim: value ?? "GitHub"))
    }

    func named(_ title: String) -> Self {
        var named = self
        named.title = title
        return named
    }

    private var tech: String {
        guard let value, let host = options.first(where: { $0.value == value })?.host else { return "actions" }
        return hosts.first { $0.host == host }?.kind == .mac ? "macos" : "linux"
    }
}
