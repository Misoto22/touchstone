import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// What a machine is used for now: by which sessions, CI jobs and projects, what is drawn there, and which models lie on it.
struct InUse: View {
    var machine: Machine
    var at: Date
    @Environment(AppModel.self) private var app

    var body: some View {
        let uses = app.uses[machine.id]?.value, studio = app.studios.value?.first { $0.id == machine.id }
        Group {
            if let uses, uses.at != nil {
                MemoryMap(shares: uses.shares, machine: machine)
                ShortSection("Used by", items: uses.shares.filter { $0.kind != .other }, most: 6) { ShareRow(share: $0, machine: machine) }
            } else if let uses, !uses.problem.isEmpty {
                Sign(Text(verbatim: uses.problem), "wifi.slash", .amber).font(.app(.subheadline))
            } else { Pending(trouble: app.uses[machine.id]?.trouble) }
            if let studio { Pictures(studio: studio, at: at) }
            if let place = app.locals.value?.first(where: { $0.machine == machine.id }), place.servers.contains(where: { !$0.models.isEmpty }) { LocalShelf(place: place) }
            Models(studio: studio, kept: uses?.models ?? [])
        }
        .follows(.uses(machine: machine.id), .studios, .locals, .projects, .talks)
    }
}

/// Who holds its memory, and how much nobody does.
private struct MemoryMap: View {
    var shares: [UsesShare]
    var machine: Machine
    @Environment(AppModel.self) private var app

    var body: some View {
        let held = shares.filter { $0.memory > 0 }.sorted { $0.memory > $1.memory }
        let free = machine.memoryTotal - held.reduce(0) { $0 + $1.memory }
        if held.count > 1 {
            VStack(alignment: .leading, spacing: Space.title) {
                SectionTitle(title: Text("Memory"), note: machine.memoryTotal > 0 ? Text("\(size(max(free, 0))) free") : nil)
                let tiles = held.map { MapTile(id: id($0), title: title($0), detail: Text(verbatim: size($0.memory)), amount: $0.memory) }
                TileMap(tiles: free > 0 ? tiles + [MapTile(id: "", title: Text("Free"), detail: Text(verbatim: size(free)), amount: free, isFree: true)] : tiles, height: 220) { tile in
                    if let share = held.first(where: { id($0) == tile.id }) {
                        if share.project.isEmpty { Image(systemName: share.kind.symbol).imageScale(.small) } else { TalkTile(name: share.project, size: 16) }
                    }
                }
            }
        }
    }

    private func id(_ share: UsesShare) -> String { "\(share.kind) \(share.name) \(share.project) \(share.session)" }

    private func title(_ share: UsesShare) -> Text {
        if !share.session.isEmpty, let talk = app.talks.value?.sessions.first(where: { $0.id == share.session && $0.machine == machine.id }) { return Text(verbatim: talk.name) }
        return share.project.isEmpty ? Text(share.kind.title) : Text(verbatim: share.project)
    }
}

/// One user of the machine, and how much of its processor and memory it takes.
private struct ShareRow: View {
    var share: UsesShare
    var machine: Machine
    @Environment(AppModel.self) private var app

    private var talk: Talk? { share.session.isEmpty ? nil : app.talks.value?.sessions.first { $0.id == share.session && $0.machine == machine.id } }

    var body: some View {
        if let talk { NavigationLink(value: Place.session(talk.key)) { row }.buttonStyle(Pressable()) } else { row }
    }

    private var row: some View {
        Row(title: title, way: talk == nil ? .still : .on) {
            if share.project.isEmpty { TechIcon(name: share.kind.tech, symbol: share.kind.symbol) } else { TalkTile(name: share.project) }
        } detail: {
            HStack(spacing: 5) {
                if !share.project.isEmpty { Image(systemName: share.kind.symbol).imageScale(.small) }
                facts.oneLine()
            }
        } end: {
            EndShare(share: min(share.used / Double(max(machine.cores, 1)), 1))
        } under: {
        }
    }

    private var title: Text {
        if let talk { return Text(verbatim: talk.name) }
        return share.project.isEmpty ? Text(share.kind.title) : Text(verbatim: share.project)
    }

    private var facts: Text {
        let memory = Text(verbatim: size(share.memory))
        let what = share.project.isEmpty ? memory : talk != nil ? Text("\(share.project) · \(memory)") : Text("\(Text(share.kind.title)) · \(memory)")
        return share.graphics > 0 ? Text("\(what) · GPU \(size(share.graphics))") : what
    }
}

extension UsesShareKind {
    var title: LocalizedStringResource {
        switch self {
        case .session: "Session"
        case .ci: "CI"
        case .project: "Started by hand"
        case .pictures: "Image models"
        case .models: "Language models"
        case .simulators: "Simulators"
        case .build: "Builds"
        case .containers: "Containers"
        case .database: "Databases"
        case .browser: "Browser"
        case .other: "Everything else"
        }
    }

    var symbol: String {
        switch self {
        case .session: "bubble.left.and.bubble.right"
        case .ci: "gearshape.2"
        case .project: "terminal"
        case .pictures: "photo.on.rectangle.angled"
        case .models: "brain"
        case .simulators: "iphone"
        case .build: "hammer"
        case .containers: "shippingbox"
        case .database: "cylinder.split.1x2"
        case .browser: "globe"
        case .other: "ellipsis"
        }
    }

    /// The mark that stands for it, or a name that has none.
    var tech: String {
        switch self {
        case .ci: "actions"
        case .containers: "docker"
        case .database: "postgres"
        case .build: "xcode"
        case .browser: "chrome"
        default: ""
        }
    }
}

/// What is drawn now, what waits, and what was drawn last, each with who asked for it.
private struct Pictures: View {
    var studio: Studio
    var at: Date

    var body: some View {
        if !studio.problem.isEmpty { Sign(Text(verbatim: studio.problem), "photo.badge.exclamationmark", .amber).font(.app(.subheadline)) }
        ShortSection("Images and video", items: studio.works, most: 4, texts: { [$0.words, $0.project, $0.model] }) { PictureRow(work: $0.made(in: studio.id), at: at) }
    }
}

private struct PictureRow: View {
    var work: StudioWork
    var at: Date
    @State private var isOpen = false
    @Environment(AppModel.self) private var app

    private var talk: Talk? { work.session.isEmpty ? nil : app.talks.value?.sessions.first { $0.id == work.session } }

    var body: some View {
        Button { isOpen = true } label: {
            Row(title: work.words.isEmpty ? Text("Without words") : Text(verbatim: work.words), way: .on) {
                Group {
                    if work.files > 0 { PictureFace(shot: Shot(work: work)) } else { WorkIcon(symbol: work.use == .video ? "film" : "photo", tint: work.hue.tint, size: Space.icon) }
                }
                .frame(width: Space.icon, height: Space.icon).clipShape(.rect(cornerRadius: 12, style: .continuous))
            } detail: {
                HStack(spacing: 5) {
                    if !work.project.isEmpty { TalkTile(name: work.project, size: 16) }
                    Text(verbatim: [work.project, work.model].filter { !$0.isEmpty }.joined(separator: " · ")).oneLine()
                }
            } end: {
                if work.state == .done, let finished = work.finished { When(date: finished, at: at) } else { work.sign.font(.app(.footnote)) }
            } under: {
            }
        }
        .buttonStyle(Pressable())
        .sheet(isPresented: $isOpen) { WorkSheet(work: work, talk: talk, at: at).asSheet() }
    }
}

extension StudioWork {
    fileprivate var hue: Hue { state == .failed ? .red : state == .running ? .blue : .gray }
    fileprivate var sign: Sign {
        switch state {
        case .running: Sign(Text("Drawing"), "paintbrush", .blue)
        case .waiting: Sign(Text("Waiting"), "clock", .amber)
        case .failed: Sign(Text("Failed"), "xmark", .red)
        case .done, .other: Sign(Text("Done"), "checkmark", .green)
        }
    }
}

/// Where a picture will be: what goes on with it until it is there, or why it is not.
private struct Easel: View {
    var work: StudioWork
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        ZStack { if work.state == .running { Noise() } else { theme.ink.opacity(0.05) } }
            .aspectRatio(1.5, contentMode: .fit).clipShape(.rect(cornerRadius: 12, style: .continuous)).overlay { work.sign.font(.app(.subheadline, .medium)) }
    }
}

/// One of them large, with the words it was asked for in and the session that asked.
private struct WorkSheet: View {
    var work: StudioWork
    var talk: Talk?
    var at: Date
    @Environment(\.way) private var way
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        NavigationStack {
            SheetPage(Text(verbatim: work.model), leaves: .close) {
                if work.files > 0 { LargeFace(shot: Shot(work: work)).aspectRatio(work.ratio, contentMode: .fit).clipShape(.rect(cornerRadius: 12, style: .continuous)).frame(maxWidth: .infinity) } else { Easel(work: work) }
                if !work.words.isEmpty { Text(verbatim: work.words).font(.app(.body)).foregroundStyle(theme.ink).textSelection(.enabled) }
                RowSection("Made with") {
                    Row(title: Text(verbatim: work.model)) { TechIcon(name: work.model, symbol: work.use == .video ? "film" : "photo") } detail: {
                        if let at = work.at, let finished = work.finished, finished > at { Text("Took \(Duration.seconds(finished.timeIntervalSince(at)).formatted(.units(allowed: [.minutes, .seconds], width: .narrow)))").oneLine() } else { work.sign }
                    } end: { if let finished = work.finished { When(date: finished, at: at).font(.app(.footnote)) } } under: {}
                    if let place = app.control.value?.machines.first(where: { $0.id == work.studio }) {
                        Row(title: Text(verbatim: place.name)) { MachineIcon(machine: place, size: Space.icon) } detail: {} end: {} under: {}
                    }
                }
                if !work.project.isEmpty { RowSection("Asked by") {
                    if let talk {
                        Button { dismiss(); app[way].append(.session(talk.key)) } label: {
                            Row(title: Text(verbatim: talk.name), way: .on) { TalkTile(name: work.project) } detail: { Text(verbatim: work.project).oneLine() } end: {} under: {}
                        }
                        .buttonStyle(Pressable())
                    } else { Row(title: Text(verbatim: work.project)) { TalkTile(name: work.project) } detail: {} end: {} under: {} }
                } }
            }
        }
    }
}

/// The models on a machine, by what they are for.
private struct Models: View {
    var studio: Studio?
    var kept: [UsesKept]

    private struct Entry: Identifiable {
        var name: String
        var use: String
        var size: Double?
        var id: String { "\(use) \(name)" }
    }

    var body: some View {
        let ready = (studio?.models ?? []).map { Entry(name: $0.name, use: "\($0.use)") }
        ShortSection("Models", items: ready + kept.map { Entry(name: $0.name, use: $0.use, size: $0.size) }, most: 5, texts: { [$0.name, $0.use] }) { each in
            Row(title: Text(verbatim: each.name.split(separator: "/").last.map(String.init) ?? each.name)) {
                TechIcon(name: each.name, symbol: Self.look(each.use).symbol)
            } detail: {
                (each.size == nil ? Text("\(Text(Self.look(each.use).name)) · ready in ComfyUI") : Text("\(Text(Self.look(each.use).name)) · on disk")).oneLine()
            } end: {
                if let bytes = each.size { Text(verbatim: Touchstone.size(bytes)).font(.app(.footnote).monospacedDigit()).foregroundStyle(Hue.gray.words) }
            } under: {
            }
        }
    }

    private static func look(_ use: String) -> (name: LocalizedStringResource, symbol: String, hue: Hue) {
        switch use {
        case "image": ("Images", "photo", .blue)
        case "video": ("Video", "film", .amber)
        case "speech": ("Speech", "waveform", .green)
        case "search": ("Search", "magnifyingglass", .gray)
        default: ("Language", "text.bubble", .gray)
        }
    }
}
