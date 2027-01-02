import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Begins a session: on which machine, in which project, with a branch of its own or not, and what it is to do.
struct NewSession: View {
    var machine: String?
    var project: String?
    /// Only the field and what belongs to it, as the beginning of a page.
    var isOnPage = false
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.misotoTheme) private var theme
    @State private var chosen: String?
    @State private var spot: Spot?
    @State private var isApart = true
    @State private var type = "feat"
    @State private var topic = ""
    @State private var scope = ""
    @State private var manner: Manner?
    @State private var attachments = Attachments()
    @State private var problem: String?
    @State private var usesChrome = false
    @State private var switches: KitSwitches?
    @State private var picksSpot = false

    /// A checkout that is there, or a repository that will be cloned.
    enum Spot: Hashable {
        case folder(String)
        case repository(String)
    }

    private var wording: Wording { app.drafts.of(Drafts.new) }
    private var talks: Talks? { app.talks.value }
    private var place: TalksPlace? {
        let all = talks?.environments ?? []
        return all.first { $0.machine == chosen ?? machine } ?? all.first(where: \.isHere) ?? all.first
    }

    var body: some View {
        Group { if isOnPage { onPage } else { sheet } }
            .refusal($problem)
            .task {
                await app.readTalks()
                if app.providers.value == nil { await app.readProviders() }
                if app.conventions.value == nil { await app.readConventions() }
                if spot == nil { take(project) }
            }
            .onChange(of: app.beginsIn, initial: true) { if let made = app.beginsIn { (spot, app.beginsIn) = (.repository(made), nil) } }
            .task(id: app.along) { if let picture = app.along { app.along = nil; await attachments.add(photo: picture, app.client) } }
            .follows(.locals)
            .onChange(of: project) { take(project) }
            .onChange(of: machine) { if let machine { choose(machine) } }
    }

    /// The checkout of a project, where the machine has one.
    private func take(_ project: String?) {
        guard let project, let folder = place?.folders.first(where: { $0.isMain && ($0.project.lowercased() == project.lowercased() || app.project(called: $0.project)?.name == project) }) else { return }
        spot = .folder(folder.folder)
    }

    @ViewBuilder private var onPage: some View {
        if let place {
            VStack(alignment: .leading, spacing: 8) {
                composer(place).padding(.horizontal, -Space.field).padding(.bottom, -8).zIndex(1).environment(\.isOnPage, true)
                HStack(spacing: 4) {
                    Chip(title: "Machine", words: Text(verbatim: place.name)) {
                        if let machine = app.control.value?.machines.first(where: { $0.id == place.machine }) { SystemMark(kind: machine.kind, size: 15) } else { Image(systemName: "desktopcomputer") }
                    } options: {
                        Picker("Machine", selection: Binding { place.machine } set: { choose($0) }) { ForEach(talks?.environments ?? []) { Text(verbatim: $0.name).tag($0.machine) } }
                    }
                    Button { picksSpot = true } label: {
                        ChipFace(words: spotName.map { Text(verbatim: $0) } ?? Text("Choose a project")) { if let spotName { TalkTile(name: folder?.project ?? spotName, size: 16) } else { Image(systemName: "folder") } }
                    }
                    .buttonStyle(.plain).choosing($picksSpot) { SpotPicker(place: place, spot: $spot) }
                    if spot != nil {
                        Button { withAnimation(Moves.room) { isApart.toggle() } } label: {
                            ChipFace(words: isApart ? Text("Own branch") : Text(verbatim: folder?.branch ?? "")) { Image(systemName: isApart ? "arrow.triangle.branch" : "folder") }
                        }
                        .buttonStyle(.plain).accessibilityLabel(Text("Its own branch and folder")).accessibilityAddTraits(isApart ? .isSelected : []).transition(.opacity)
                    }
                    if !place.problem.isEmpty { Sign(Text("This machine is away. It begins when it is back."), "wifi.slash", .amber).font(.app(.footnote)).padding(.leading, 8) }
                }
                // Its first mark stands under the first letter of the field.
                .padding(.leading, Space.margin - 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(Moves.choice, value: spot)
        }
    }

    private var sheet: some View {
        NavigationStack {
            SheetPage(Text("New session"), leaves: .close, spacing: 20) {
                    if let place {
                        MachineFilterOne(places: talks?.environments ?? [], chosen: Binding { place.machine } set: { choose($0) })
                        if !place.problem.isEmpty { Sign(Text("This machine is away. It begins when it is back."), "wifi.slash", .amber).font(.app(.footnote)) }
                        VStack(spacing: 0) {
                            NavigationLink { SpotPicker(place: place, spot: $spot) } label: { spotRow(place) }.buttonStyle(Pressable())
                            if spot != nil {
                                Between()
                                Toggle(isOn: $isApart.animation(Moves.choice)) { Label("Its own branch and folder", systemImage: "arrow.triangle.branch").font(.app(.callout)) }
                                    .tint(theme.accent).padding(.horizontal, Space.margin).frame(minHeight: Ground.plain)
                                if isApart { work }
                            }
                        }
                        .rows()
                    } else if talks != nil { EmptyScene("No machine can take a session", systemImage: "desktopcomputer.trianglebadge.exclamationmark") } else { Pending(trouble: app.talks.trouble, minHeight: 200) }
            } foot: {
                if let place { composer(place) }
            }
        }
    }

    private func choose(_ machine: String) {
        // The same project is mostly there as well.
        let name = spotName
        (chosen, manner) = (machine, nil)
        guard case .folder = spot else { return }
        let there = talks?.environments.first { $0.machine == machine }?.folders.first { $0.isMain && $0.name == name }
        spot = there.map { .folder($0.folder) }
    }

    private var folder: TalksPlaceFolder? { if case .folder(let path) = spot { place?.folders.first { $0.folder == path } } else { nil } }
    private var spotName: String? {
        switch spot {
        case .folder: folder?.name
        case .repository(let name): name.split(separator: "/").last.map(String.init)
        case nil: nil
        }
    }

    private func spotRow(_ place: TalksPlace) -> some View {
        Row(title: spotName.map { Text(verbatim: $0) } ?? Text("Choose a project"), way: .on) {
            if let spotName { TalkTile(name: folder?.project ?? spotName) } else { WorkIcon(symbol: "folder", tint: Hue.gray.tint, size: Space.icon) }
        } detail: {
            switch spot {
            case .folder(let path): Text(verbatim: folder.map { $0.branch.isEmpty ? path : $0.branch } ?? path).oneLine()
            case .repository: Text("Will be cloned first").oneLine()
            case nil: Text("Or none, for a plain talk").oneLine()
            }
        } end: {
        } under: {
        }
    }

    @ViewBuilder
    private var work: some View {
        let rules = spotName.flatMap { name in app.project(called: name).flatMap { app.conventions.value?.projects[$0.name] } } ?? app.conventions.value?.common
        Between()
        HStack(spacing: 10) {
            Menu { Picker("Type", selection: $type) { ForEach(rules?.types ?? ["feat", "fix"], id: \.self) { Text(verbatim: $0).tag($0) } } } label: {
                HStack(spacing: 4) { Text(verbatim: type); Image(systemName: "chevron.up.chevron.down").font(.app(.caption2)) }.font(.app(.callout, .semibold)).foregroundStyle(theme.ink).frame(minHeight: 44)
            }
            TextField("Topic, in a few words", text: $topic).font(.app(.callout)).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField(rules?.scope == .required ? "Scope" : "Scope, if any", text: $scope).font(.app(.callout)).textInputAutocapitalization(.never).autocorrectionDisabled().frame(width: 110)
        }
        .padding(.horizontal, Space.margin)
    }

    private func composer(_ place: TalksPlace) -> some View {
        let now = manner ?? place.usual
        func part<Value>(_ path: WritableKeyPath<Manner, Value>) -> Binding<Value> {
            Binding { (manner ?? place.usual)[keyPath: path] } set: { value in
                var next = manner ?? place.usual
                next[keyPath: path] = value
                manner = next
            }
        }
        return Composer(wording: wording, place: hintPlace(place, now), attachments: attachments, chrome: now.provider == "claude" ? $usesChrome : nil, kit: KitChoice.isFor(now.provider) ? KitChoice(project: spotName.flatMap { app.project(called: $0)?.name } ?? "", machine: place.machine, provider: now.provider, own: $switches) : nil, prompt: "What is to be done?", begins: isOnPage ? Binding { app.beginsSession } set: { app.beginsSession = $0 } : nil, ready: isApart && spot != nil ? nil : opening(now), getReady: { try? await app.client?.perform(.ready(machine: place.machine, to: nil, opening: $0)) }, send: { words, _ in await begin(words, place, now) }) {
            ModeChip(mode: part(\.mode))
            ModelChip(providers: app.providers.value ?? [], place: place, locals: app.locals.value?.first { $0.machine == place.machine }?.servers.filter(\.isOn).flatMap(\.models) ?? [], provider: part(\.provider), name: part(\.name), effort: part(\.effort))
        }
    }

    /// Who will work, where and how.
    private func opening(_ manner: Manner) -> Opening {
        var opening = Opening(text: "", mode: manner.mode, name: manner.name, effort: manner.effort, chrome: usesChrome && manner.provider == "claude", switches: switches, provider: manner.provider)
        // A model of that machine, which Claude Code works with there.
        if manner.provider == "local" { (opening.provider, opening.local, opening.name, opening.effort) = ("claude", manner.name, "", "") }
        switch spot {
        case .folder(let path): opening.folder = path
        case .repository(let name): opening.repository = name
        case nil: break
        }
        return opening
    }

    /// What is in the folder it will work in. One that is made or cloned first is like the one it comes from.
    private func hintPlace(_ place: TalksPlace, _ manner: Manner) -> HintPlace {
        let folder = if case .folder(let path) = spot { path } else { "" }
        return HintPlace(machine: place.machine, folder: folder, hasCommands: manner.provider == "claude")
    }

    private func begin(_ words: String, _ place: TalksPlace, _ manner: Manner) async -> Bool {
        guard let client = app.client else { return false }
        var opening = opening(manner)
        (opening.text, opening.files) = (words, attachments.given)
        if spot != nil, isApart {
            opening.apart = true
            opening.work = .init(type: type, scope: scope, topic: topic.isEmpty ? String(words.prefix(50)) : topic)
        }
        var opened: Done?
        problem = await whyRefused { opened = try await client.perform(.begin(machine: place.machine, opening: opening)) }
        guard problem == nil else { return false }
        await app.readTalks()
        if !isOnPage { dismiss() }
        if let id = opened?.id { app.paths[.sessions, default: []].append(.session(.init(machine: place.machine, provider: opening.provider, id: id))); app.tab = .sessions }
        return true
    }
}

/// As `MachineFilter`, where one has to be chosen.
private struct MachineFilterOne: View {
    var places: [TalksPlace]
    @Binding var chosen: String
    @Environment(AppModel.self) private var app
    @Namespace private var space
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            ForEach(places) { place in
                let isChosen = place.machine == chosen
                Button { withAnimation(Moves.choice) { chosen = place.machine } } label: {
                    VStack(spacing: 8) {
                        if let machine = app.control.value?.machines.first(where: { $0.id == place.machine }) { MachineIcon(machine: machine, size: 38) } else { WorkIcon(symbol: "desktopcomputer", tint: Hue.gray.tint, size: 38) }
                        Text(verbatim: place.name).font(.app(.footnote, .semibold)).foregroundStyle(isChosen ? theme.ink : theme.secondaryInk).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .padding(.vertical, 12).padding(.horizontal, 6).frame(maxWidth: .infinity).card()
                    .overlay { if isChosen { RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous).strokeBorder(theme.accent, lineWidth: Ground.ring).matchedGeometryEffect(id: "chosen", in: space) } }
                }
                .buttonStyle(Pressable()).accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }
}

/// The checkouts of a machine, and every repository that is not there yet.
struct SpotPicker: View {
    var place: TalksPlace
    @Binding var spot: NewSession.Spot?
    @State private var words = ""
    @Environment(AppModel.self) private var app
    private let dismiss = Leave()

    private struct Choice: Identifiable {
        var id: NewSession.Spot
        var name: String
        var project: String
        var detail: String
    }

    var body: some View {
        let here = place.folders.map { Choice(id: .folder($0.folder), name: $0.name, project: $0.project, detail: $0.branch.isEmpty ? $0.folder : $0.branch) }
        let names = Set(place.folders.map { $0.name.lowercased() })
        let more = (app.projects.value ?? []).flatMap { project in project.repositories.filter { !names.contains($0.name.lowercased()) }.map { Choice(id: .repository($0.repository), name: $0.name, project: project.name, detail: $0.repository) } }
        SheetPage(Text("Project")) {
            TextField("Search", text: $words).seeking()
            section("On this machine", here.filter { [$0.name, $0.detail].match(words) })
            section("On GitHub", more.filter { [$0.name, $0.detail].match(words) })
        } choice: {
            if spot != nil { Button("No project") { spot = nil; dismiss() }.buttonStyle(.quiet) }
        }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringResource, _ choices: [Choice]) -> some View {
        if !choices.isEmpty {
            RowSection(title, note: Text(choices.count, format: .number)) {
                ForEach(choices) { choice in
                    Button { spot = choice.id; dismiss() } label: {
                        Row(title: Text(verbatim: choice.name)) { TalkTile(name: choice.project) } detail: { Text(verbatim: choice.detail).oneLine() } end: {
                            if choice.id == spot { Image(systemName: "checkmark").foregroundStyle(Hue.blue.words) }
                        } under: {}
                    }
                    .buttonStyle(Pressable())
                }
            }
        }
    }
}
