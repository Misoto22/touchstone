import MisotoComponents
import MisotoTheme
import SwiftUI

/// A project as its first page would tell it to somebody new: what it is, what it is built with and leans on, where the work on it is
/// done and by which rules, and who does it. What waits for the owner comes right after its name, in a line.
struct Overview: View {
    var project: Project
    var at: Date
    var open: (Place.Part) -> Void

    var body: some View {
        ProjectHead(project: project, at: at)
        NeedsOwner(matters: project.matters)
        BuiltWith(project: project, at: at)
        LeansOn(project: project)
        Workshop(project: project)
        Workers(project: project, open: open)
    }
}

/// What waits for the owner, in one line. Where that is more than one thing, it leads to all of them.
private struct NeedsOwner: View {
    var matters: [Matter]
    @State private var showsAll = false

    var body: some View {
        if let first = matters.first {
            Group {
                if matters.count == 1 { NavigationLink(value: first.way) { line(first) } } else { Button { showsAll = true } label: { line(first) } }
            }
            .buttonStyle(Pressable())
            .navigationDestination(isPresented: $showsAll) {
                AllOfThem(title: "Needs you", items: matters, inset: Space.words) { matter in
                    NavigationLink(value: matter.way) { MatterRow(matter: matter, namesProject: false) }.buttonStyle(Pressable())
                }.opensAsPage()
            }
        }
    }

    private func line(_ first: Matter) -> some View {
        HStack(spacing: 10) {
            Image(systemName: first.symbol).imageScale(.small).foregroundStyle(first.hue.words).accessibilityHidden(true)
            first.words.foregroundStyle(first.hue.words).lineLimit(1)
            Spacer(minLength: 8)
            if matters.count > 1 { Text("\(matters.count - 1) more").foregroundStyle(Hue.gray.words).fixedSize() }
            Chevron()
        }
        .font(.app(.subheadline, .medium)).padding(.horizontal, Space.margin).frame(minHeight: 44)
        .background(first.hue.tint.soft, in: .rect(cornerRadius: Ground.radius, style: .continuous)).contentShape(.rect).accessibilityElement(children: .combine)
    }
}

/// What it is, and where it lives.
private struct ProjectHead: View {
    var project: Project
    var at: Date
    /// With a pointer, it says only then that it can be changed.
    @State private var isOverIcon = false
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Button { app.iconFor = project.name } label: {
                    ProjectTile(project, size: 60).overlay(alignment: .bottomTrailing) {
                        Image(systemName: "pencil").font(.system(size: 10, weight: .bold)).foregroundStyle(theme.secondaryInk)
                            .frame(width: 22, height: 22).background(theme.colors.surface, in: .circle).overlay { Circle().strokeBorder(theme.hairline) }.offset(x: 6, y: 6).accessibilityHidden(true)
                            .opacity(Ground.namesOnPage && !isOverIcon ? 0 : 1).scaleEffect(Ground.namesOnPage && !isOverIcon ? 0.6 : 1).animation(Moves.choice, value: isOverIcon)
                    }
                }
                .buttonStyle(Pressable()).accessibilityLabel(Text("Change icon")).accessibilityIdentifier("change icon").onHover { isOverIcon = $0 }
                VStack(alignment: .leading, spacing: 3) {
                    // On a phone it stands in the bar already.
                    if Ground.namesOnPage { Text(verbatim: project.name).font(Ground.head).foregroundStyle(theme.ink).lineLimit(1).accessibilityAddTraits(.isHeader) }
                    if !project.about.isEmpty { Text(verbatim: project.about).font(.app(.subheadline)).foregroundStyle(theme.ink).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
                    Awaited(project.lastCommit.map { Text("Last commit \(ago($0, at: at))") } ?? silence, width: 130).font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
                }
                Spacer(minLength: 0)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(project.repositories) { place in
                        if let url = place.url { chip(url, place.name, by: "github", "chevron.left.forwardslash.chevron.right", isLocked: place.development?.private == true) }
                    }
                    ForEach(pages, id: \.self) { chip($0, $0.host() ?? $0.absoluteString, by: "", "globe") }
                    ForEach((app.releases.value?.apps ?? []).filter { $0.project == project.name }) { one in
                        NavigationLink(value: Place.release(one.bundle)) { label(one.name, by: "appstore", "bag") }.buttonStyle(Pressable())
                    }
                }
            }
            .scrollIndicators(.hidden).contentMargins(.horizontal, Space.margin, for: .scrollContent).padding(.horizontal, -Space.margin)
        }
    }

    /// Nil while there is still hope.
    private var silence: Text? {
        if !project.problem.isEmpty { return Text("GitHub did not answer") }
        return project.repositories.allSatisfy { $0.development != nil } ? Text("No commits yet") : nil
    }

    private func chip(_ url: URL, _ words: String, by maker: String, _ symbol: String, isLocked: Bool = false) -> some View {
        Link(destination: url) { label(words, by: maker, symbol, isLocked: isLocked) }.buttonStyle(Pressable()).accessibilityLabel(Text("Open \(words)"))
    }

    private func label(_ words: String, by maker: String, _ symbol: String, isLocked: Bool = false) -> some View {
        HStack(spacing: 6) {
            if let tech = Tech(maker) { TechMark(tech: tech) } else { Image(systemName: symbol).imageScale(.small).foregroundStyle(theme.secondaryInk) }
            Text(verbatim: words).lineLimit(1).truncationMode(.middle)
            if isLocked { Image(systemName: "lock.fill").imageScale(.small).foregroundStyle(theme.secondaryInk) }
        }
            .font(.app(.footnote, .medium)).foregroundStyle(theme.ink)
            .padding(.horizontal, 12).frame(minHeight: 34)
            .background(theme.colors.surface, in: .rect(cornerRadius: Ground.corner, style: .continuous)).overlay { RoundedRectangle(cornerRadius: Ground.corner, style: .continuous).strokeBorder(theme.hairline) }
            .contentShape(.capsule).padding(.vertical, 5)
    }

    /// Only web addresses: anybody who may edit the repository can write something else there.
    private var pages: [URL] {
        project.repositories.compactMap { URL(string: $0.development?.homepage ?? "") }.filter { $0.scheme == "https" || $0.scheme == "http" }
            .reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

extension Repository {
    /// Its page on GitHub.
    var url: URL? { URL(string: "https://github.com/\(repository)") }
}

/// Its parts, each with what it is made with and where that lies.
private struct BuiltWith: View {
    var project: Project
    var at: Date

    var body: some View {
        let parts = project.parts
        if parts.isEmpty, !project.techs.isEmpty {
            RowSection("Built with") { ForEach(project.techs, id: \.self) { name in Row(title: Text(verbatim: name)) { TechIcon(name: name, symbol: "chevron.left.forwardslash.chevron.right") } detail: {} end: {} under: {} } }
        } else if !parts.isEmpty {
            RowSection("Built with") {
                ForEach(parts.count > 5 ? Array(parts.prefix(4)) : parts) { ProjectPartRow(project: project, part: $0, at: at, isShort: true) }
                if parts.count > 5 { NavigationLink(value: Place.list(.parts, project: project.name)) { AllLine(count: parts.count) }.buttonStyle(Pressable()) }
            }
        }
    }
}

/// The owner's other projects that it uses, and those that use it, by name.
private struct LeansOn: View {
    var project: Project
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    private static let most = 6

    private struct Other: Identifiable {
        var id: String
        var version = ""
        var isBehind = false
    }

    var body: some View {
        let needs = Dictionary(grouping: (project.needs ?? []).filter { $0.on != project.name }, by: \.on)
        let own = needs.map { name, all in Other(id: name, version: (all.first(where: \.isBehind) ?? all.first { !$0.version.isEmpty })?.version ?? "", isBehind: all.contains(where: \.isBehind)) }
            .sorted { ($0.isBehind ? 0 : 1, $0.id) < ($1.isBehind ? 0 : 1, $1.id) }
        let others = (app.projects.value ?? []).using(project.name).map { Other(id: $0.project.name) }.sorted { $0.id < $1.id }
        if !own.isEmpty || !others.isEmpty {
            VStack(alignment: .leading, spacing: Space.title) {
                SectionTitle(title: Text("Dependencies"))
                NavigationLink(value: Place.list(.dependencies, project: project.name)) {
                    HStack(spacing: Space.gap) {
                        VStack(alignment: .leading, spacing: 14) {
                            line("Uses", own)
                            line("Used by", others)
                        }
                        Spacer(minLength: 0)
                        Chevron()
                    }
                    .padding(Space.margin).card().contentShape(.rect)
                }
                .buttonStyle(Pressable())
            }
        }
    }

    @ViewBuilder
    private func line(_ title: LocalizedStringResource, _ all: [Other]) -> some View {
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
                FlowLine(spacing: 14) {
                    ForEach(all.prefix(Self.most)) { one in
                        HStack(spacing: 6) {
                            TalkTile(name: one.id, size: 20)
                            Text(verbatim: one.id).font(.app(.subheadline, .medium)).foregroundStyle(theme.ink)
                            if !one.version.isEmpty { Text(verbatim: one.version).font(.app(.footnote).monospacedDigit()).foregroundStyle(one.isBehind ? Hue.amber.words : theme.secondaryInk) }
                        }
                        .lineLimit(1)
                    }
                    if all.count > Self.most { Text("\(all.count - Self.most) more").font(.app(.subheadline)).foregroundStyle(theme.secondaryInk) }
                }
            }
        }
    }
}

/// Where it is checked out, and the rules of the work on it.
private struct Workshop: View {
    var project: Project
    @Environment(AppModel.self) private var app

    private struct Checkout: Identifiable {
        var place: TalksPlace
        var main: TalksPlaceFolder?
        var trees: Int
        var id: String { place.machine }
    }

    private var checkouts: [Checkout] {
        let names = Set([project.name.lowercased()] + project.repositories.map { $0.name.lowercased() })
        return (app.talks.value?.environments ?? []).compactMap { place in
            // A worktree lies in a folder called after its repository.
            let own = place.folders.filter { folder in names.contains(folder.project.lowercased()) || folder.folder.lowercased().split(separator: "/").contains { names.contains(String($0)) } }
            return own.isEmpty ? nil : Checkout(place: place, main: own.first(where: \.isMain), trees: own.count { !$0.isMain })
        }
    }

    var body: some View {
        let checkouts = checkouts, rules = app.conventions.value.map { $0.projects[project.name] ?? $0.common }
        RowSection("Development environment") {
            ForEach(checkouts) { each in
                NavigationLink(value: Place.machine(each.id)) {
                    Row(title: Text(verbatim: each.place.name), way: .on) {
                        if let machine = app.control.value?.machines.first(where: { $0.id == each.id }) { MachineIcon(machine: machine) } else { WorkIcon(symbol: "desktopcomputer", tint: Hue.gray.tint, size: Space.icon) }
                    } detail: {
                        Text(verbatim: [each.main.map { $0.folder.replacing(/^\/(Users|home)\/[^\/]+/, with: "~") } ?? "", each.main?.branch ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).oneLine()
                    } end: {
                        if each.trees > 0 { Text("\(each.trees) worktrees").font(.app(.footnote)) }
                    } under: {}
                }
                .buttonStyle(Pressable())
            }
            if checkouts.isEmpty {
                Row(title: Text("On no machine yet")) { WorkIcon(symbol: "desktopcomputer", tint: Hue.gray.tint, size: Space.icon) } detail: {
                    Awaited(app.talks.value == nil && app.talks.trouble == nil ? nil : Text("Clone it where you work, and sessions can begin there"), width: 160)
                } end: {} under: {}
            }
            if !checkouts.isEmpty {
                NavigationLink(value: Place.worktrees(project.name)) {
                    Row(title: Text("Worktrees"), way: .on) { WorkIcon(symbol: "arrow.triangle.branch", tint: Hue.gray.tint, size: Space.icon) } detail: {
                        Text("What each holds, and which can go").oneLine()
                    } end: {} under: {}
                }
                .buttonStyle(Pressable())
            }
            NavigationLink(value: Place.kit(project.name)) {
                Row(title: Text("Skills and MCP"), way: .on) { WorkIcon(symbol: "puzzlepiece.extension", tint: Hue.gray.tint, size: Space.icon) } detail: {
                    Text("What its sessions have at hand").oneLine()
                } end: {} under: {}
            }
            .buttonStyle(Pressable())
            NavigationLink(value: Place.conventions(project.name)) {
                Row(title: Text("Conventions"), way: .on) { WorkIcon(symbol: "checkmark.shield", tint: Hue.gray.tint, size: Space.icon) } detail: {
                    Awaited(rules.map { Text(verbatim: [$0.branch, $0.checks.beforeEnd].filter { !$0.isEmpty }.joined(separator: " · ")) } ?? (app.conventions.trouble == nil ? nil : Text("Could not be read")), width: 140).font(.code(.footnote)).oneLine()
                } end: {} under: {}
            }
            .buttonStyle(Pressable())
        }
    }
}

/// Who works on it: those who build it, those who keep it running, and who looks after the sessions.
private struct Workers: View {
    var project: Project
    var open: (Place.Part) -> Void

    var body: some View {
        RowSection("Who works on it") {
            if project.agents.contains(where: \.isSetUp) {
                line(.dev, .dev)
                line(.ops, .ops)
            } else {
                Button { open(.dev) } label: {
                    Row(title: Text("No agents yet"), way: .on) { WorkIcon(symbol: "sparkles", tint: Hue.gray.tint, size: Space.icon) } detail: { Text("What they can do here, and how to let them in").oneLine() } end: {} under: {}
                }
                .buttonStyle(Pressable())
            }
            StewardLine(project: project)
        }
    }

    @ViewBuilder
    private func line(_ duty: Duty, _ part: Place.Part) -> some View {
        let staff = project.staff(duty), busy = staff.count { !$0.running.isEmpty }
        if !staff.isEmpty {
            Button { open(part) } label: {
                Row(title: Text(duty.title), way: .on) { WorkIcon(symbol: duty.symbol, tint: (busy > 0 ? Hue.blue : .gray).tint, size: Space.icon) } detail: {
                    (busy > 0 ? Text("\(busy) at work").foregroundStyle(Hue.blue.words) : Text(freedom(of: staff).words)).oneLine()
                } end: {
                    HStack(spacing: 4) { ForEach(staff.prefix(4), id: \.name) { AgentIcon(name: $0.name, size: 24).accessibilityHidden(false).accessibilityLabel(AgentLook($0.name).title) } }
                } under: {}
            }
            .buttonStyle(Pressable())
        }
    }

    /// The least of the repositories they work in: nobody is told of more than holds everywhere.
    private func freedom(of staff: [Agent]) -> Freedom {
        let names = Set(staff.map(\.name)), all = project.repositories.filter { $0.agents.contains { names.contains($0.name) } }.map(\.freedom)
        return all.contains(.none) ? .none : all.contains(.some) ? .some : all.first ?? .none
    }
}
