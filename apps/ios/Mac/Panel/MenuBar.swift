import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// What one wants to know without opening a window: how it runs, what is left of each subscription, and what needs somebody.
struct MenuBar: View {
    static let width: CGFloat = 320
    private static let most = 4
    @Environment(AppModel.self) private var app
    @Environment(Panel.self) private var panel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @Environment(\.misotoTheme) private var theme

    private var isWell: Bool { panel.isAnswering && panel.missing.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            head
            if let providers = app.providers.value?.filter({ !$0.isNowhere && $0.tightest != nil }), !providers.isEmpty {
                rule
                section("Usage") { ForEach(providers) { left(of: $0) } }
            }
            if let projects = app.projects.value {
                let needing = projects.needing(app.outlook), working = projects.filter { $0.isBusy && $0.matters.isEmpty }
                rule
                section("Needs you", count: needing.count) {
                    if needing.isEmpty {
                        Label("Nothing needs you now", systemImage: "checkmark").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).padding(.horizontal, 8).frame(height: 30)
                    }
                    ForEach(needing.prefix(Self.most)) { line($0, $0.matters.first?.words, hue: $0.matters.first?.hue) }
                }
                if !working.isEmpty {
                    rule
                    section("At work", count: working.count) { ForEach(working.prefix(Self.most)) { line($0, nil, hue: .blue) } }
                }
            }
            rule
            VStack(spacing: 0) {
                act("Open Touchstone", "macwindow", "o") { front {} }
                act("Show the code for the phone", "qrcode") { front { (panel.part, app.showsSearch, app.showsSettings) = (.phone, false, true) } }
                act("Settings…", "gearshape", ",") { front { (app.showsSearch, app.showsSettings) = (false, true) } }
                act(panel.isAnswering ? "Restart the service" : "Start the service", "arrow.clockwise") { Task { panel.problem = await whyRefused { try await panel.restart("serve") } } }
                act("Quit Touchstone", "power", "q") { NSApp.terminate(nil) }
            }
            .padding(5)
        }
        .frame(width: Self.width).background(Ground.panel).manners()
        .follows(.projects, .providers)
        .onAppear { Look.colour() }
    }

    private var rule: some View { Rectangle().fill(theme.hairline).frame(height: 1) }

    private var head: some View {
        HStack(spacing: 8) {
            Text(verbatim: "Touchstone").font(.app(.subheadline, .semibold)).foregroundStyle(theme.ink)
            Spacer(minLength: 8)
            Circle().fill((isWell ? Hue.green : .amber).tint.ink).frame(width: 7, height: 7).accessibilityHidden(true)
            (!panel.isAnswering ? Text("The service does not run") : panel.missing.isEmpty ? Text("All is running") : Text("\(panel.missing.count) missing")).font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
        }
        .lineLimit(1).padding(.horizontal, 13).frame(height: 42)
    }

    private func section(_ title: LocalizedStringResource, count: Int = 0, @ViewBuilder _ lines: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if count > Self.most { Text(count, format: .number).monospacedDigit() }
            }
            .font(.app(.caption, .medium)).foregroundStyle(theme.secondaryInk).padding(.horizontal, 8).frame(height: 24)
            lines()
        }
        .padding(5)
    }

    private func left(of provider: Provider) -> some View {
        let share = provider.tightest?.used ?? 0
        return HStack(spacing: 8) {
            ProviderIcon(id: provider.id, size: 18).frame(width: 20)
            Text(verbatim: provider.name).foregroundStyle(theme.ink).lineLimit(1)
            Spacer(minLength: 8)
            Text(share, format: .percent.precision(.fractionLength(0))).monospacedDigit().foregroundStyle(theme.secondaryInk)
            UsageRing(share: share)
        }
        .font(.app(.subheadline)).padding(.horizontal, 8).frame(height: 30).accessibilityElement(children: .combine)
    }

    private func line(_ project: Project, _ words: Text?, hue: Hue?) -> some View {
        Button { front { app.open(project.name) } } label: {
            HStack(spacing: 8) {
                ProjectTile(project, size: 20)
                Text(verbatim: project.name).layoutPriority(1)
                Spacer(minLength: 8)
                if let words { words.font(.app(.footnote)).foregroundStyle(hue?.words ?? theme.secondaryInk).truncationMode(.tail) } else if let hue { Circle().fill(hue.tint.ink).frame(width: 6, height: 6) }
            }
        }
        .buttonStyle(SideRow())
    }

    private func act(_ title: LocalizedStringResource, _ symbol: String, _ key: Character? = nil, _ act: @escaping () -> Void) -> some View {
        let button = Button {
            dismiss()
            act()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 13)).opacity(0.75).frame(width: 20)
                Text(title)
                Spacer(minLength: 8)
                if let key { Text(verbatim: "⌘\(key.uppercased())").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).accessibilityHidden(true) }
            }
        }
        .buttonStyle(SideRow())
        return Group { if let key { button.keyboardShortcut(KeyEquivalent(key)) } else { button } }
    }

    private func front(_ then: () -> Void) {
        NSApp.activate()
        openWindow(id: "main")
        then()
        dismiss()
    }
}

/// The stone with its streak, in one colour.
struct MenuMark: View {
    var isWell: Bool

    var body: some View { Image(nsImage: isWell ? Self.stone : Self.troubled).accessibilityLabel(Text(verbatim: "Touchstone")) }

    private static let stone = drawn(isWell: true), troubled = drawn(isWell: false)

    private static func drawn(isWell: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let stone = NSBezierPath()
            stone.move(to: NSPoint(x: 9, y: 16.5))
            for point in [(15.2, 12.6), (13.6, 2.6), (4.4, 2.6), (2.8, 12.6)] { stone.line(to: NSPoint(x: point.0, y: point.1)) }
            stone.close()
            (stone.lineWidth, stone.lineJoinStyle) = (1.4, .round)
            stone.stroke()
            if isWell {
                let streak = NSBezierPath()
                streak.move(to: NSPoint(x: 6.4, y: 6.2))
                streak.line(to: NSPoint(x: 11.8, y: 11.8))
                (streak.lineWidth, streak.lineCapStyle) = (2, .round)
                streak.stroke()
            } else {
                NSBezierPath(roundedRect: NSRect(x: 8.2, y: 7.8, width: 1.6, height: 5), xRadius: 0.8, yRadius: 0.8).fill()
                NSBezierPath(ovalIn: NSRect(x: 8.1, y: 4.9, width: 1.8, height: 1.8)).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
