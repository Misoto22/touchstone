import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Pull requests that bring packages up to date. Some or all of them can be chosen and merged, one after another.
struct PackagesTopic: View {
    var places: [Repository]
    /// Over all projects, so that each row names its own.
    var isWhole: Bool
    var at: Date
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @State private var chosen: Set<String> = []
    @State private var isSending = false
    @State private var problem: String?

    private struct Entry: Identifiable {
        var place: Repository
        var change: Change
        var id: String { change.url.absoluteString }
        /// It can be chosen: not one that fails, for that is never merged.
        var isOpen: Bool { place.canUpgrade && change.checks != .failed && !place.isAsked(change) }
    }

    var body: some View {
        let all = places.flatMap { place in place.updates.map { Entry(place: place, change: $0) } }.sorted { $0.change.updated > $1.change.updated }
        Automatic(places: places)
        if all.isEmpty {
            Nothing(words: "No updates are proposed", unknown: places.count { !$0.isKnown })
        } else {
            let open = all.filter(\.isOpen), failed = all.filter { $0.change.checks == .failed }
            let asked = all.filter { $0.place.isAsked($0.change) }, rest = all.filter { !$0.isOpen && $0.change.checks != .failed && !$0.place.isAsked($0.change) }
            if !open.isEmpty { bar(open) }
            section("Queued", asked)
            section("Can be upgraded", open)
            section(places.contains(where: \.canUpgrade) ? "On GitHub only" : "Open updates", rest)
            section("CI failed", failed)
        }
        let without = places.filter { !$0.canUpgrade && !$0.updates.isEmpty }
        if !without.isEmpty {
            Text("To upgrade from here, a project needs Touchstone: \(without.map(\.name).formatted(.list(type: .and)))")
                .font(.app(.footnote)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func bar(_ open: [Entry]) -> some View {
        let picked = open.filter { chosen.contains($0.id) }, all = picked.isEmpty ? open : picked
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                isSending = true
                Task {
                    defer { isSending = false }
                    for each in all {
                        problem = await whyRefused { try await app.client?.perform(.setTask(repository: each.place.repository, text: String(each.change.number), agent: Run.upgrade)) }
                        if problem != nil { break }
                        chosen.remove(each.id)
                    }
                    await app.readProjects()
                }
            } label: {
                (picked.isEmpty ? Text("Upgrade all \(open.count)") : Text("Upgrade \(picked.count) chosen")).font(.app(.callout, .semibold)).foregroundStyle(theme.colors.onAccent).frame(maxWidth: Ground.namesOnPage ? nil : .infinity, minHeight: Ground.namesOnPage ? nil : 32)
            }
            .buttonStyle(.prominent).buttonBorderShape(.capsule).disabled(isSending)
            Text("Each is merged only when its CI passes, one after another.").font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
        }
        .refusal($problem)
    }

    private func section(_ title: LocalizedStringResource, _ items: [Entry]) -> some View {
        ShortSection(title, items: items, most: 4, texts: { [$0.change.update?.package ?? "", $0.change.title, $0.place.name] }) { each in
            HStack(spacing: 0) {
                if each.isOpen {
                    let isChosen = chosen.contains(each.id)
                    Button { withAnimation(Moves.room) { if isChosen { chosen.remove(each.id) } else { chosen.insert(each.id) } } } label: {
                        Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").font(.app(.title3)).foregroundStyle(isChosen ? theme.accent : theme.colors.tertiaryInk)
                            .frame(width: 44, height: 56).contentShape(.rect).contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain).padding(.leading, 4).padding(.trailing, -12)
                    .accessibilityLabel(Text("Choose \(each.change.update?.package ?? each.change.title)")).accessibilityAddTraits(isChosen ? .isSelected : [])
                }
                Link(destination: each.change.url) { row(each) }.buttonStyle(Pressable())
            }
            .sensoryFeedback(.selection, trigger: chosen)
        }
    }

    private func row(_ each: Entry) -> some View {
        let update = each.change.update
        return Row(title: Text(verbatim: update?.package ?? each.change.title)) {
            TechIcon(name: update?.package ?? "", source: update?.ecosystem ?? "", symbol: "shippingbox")
        } detail: {
            let what = update.flatMap { $0.count > 1 ? Text("\($0.count) packages") : $0.new.isEmpty ? nil : Text(verbatim: "\($0.old) → \($0.new)") }
            let place = Text(verbatim: isWhole || places.count > 1 ? "\(each.place.name) #\(each.change.number)" : "#\(each.change.number)")
            // Where there is room, in one line.
            if Ground.namesOnPage, let what { Text("\(what) · \(place)").oneLine() } else {
                what?.oneLine()
                place.font(.app(.footnote)).oneLine()
            }
        } end: {
            if let words = each.change.checks.title { Text(words).font(.app(.footnote)).foregroundStyle(each.change.checks.hue.words) }
        } under: {
        }
    }
}

/// Where packages are brought up to date without being asked.
private struct Automatic: View {
    var places: [Repository]
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let on = places.filter { $0.upgrades == true }
        if !on.isEmpty {
            HStack(spacing: Space.gap) {
                WorkIcon(symbol: "bolt.fill", tint: Hue.green.tint, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Upgrades by itself").font(.app(.callout, .semibold)).foregroundStyle(theme.ink)
                    Text("\(on.map(\.name).formatted(.list(type: .and))): security fixes at once, the rest after three days")
                        .font(.app(.footnote)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(Space.margin).card().accessibilityElement(children: .combine)
        }
    }
}
