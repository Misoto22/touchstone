import MisotoComponents
import MisotoTheme
import SwiftUI

/// Anything new: first what it is to be, where that was not said, and then its form.
struct NewSheet: View {
    var draft: Draft
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.misotoTheme) private var theme
    @State private var path: [Draft.Kind]
    @State private var detent: PresentationDetent

    init(draft: Draft) {
        self.draft = draft
        // A form that was asked for is the first page: there is nothing to go back to.
        _path = State(initialValue: [])
        _detent = State(initialValue: draft.kind == nil ? .medium : .large)
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group { if let kind = draft.kind { form(kind).environment(\.isFirst, true) } else { choice } }
                .navigationDestination(for: Draft.Kind.self) { form($0) }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .onChange(of: path) { if !path.isEmpty { detent = .large } }
        .task { if app.control.value == nil { await app.readControl() } }
    }

    private var choice: some View {
        SheetPage(Text(LocalizedStringResource("side.new", defaultValue: "New")), leaves: .cancel) {
            VStack(spacing: 0) {
                row(.project, "Project", "square.stack.3d.up", "A new repository at GitHub, and its first session")
                Between(inset: Space.words)
                row(.task, "Task", "text.badge.plus", "Describe a change, get a PR")
                Between(inset: Space.words)
                row(.automation, "Automation", "clock.arrow.2.circlepath", "A session that begins by itself")
                Between(inset: Space.words)
                Button { leave(to: .local(.pictures)) } label: { line("New picture", "paintbrush", "On your own machines, or by a provider") }.buttonStyle(Pressable())
                Between(inset: Space.words)
                row(.run, "Run an agent", "play", "Audit, Security, Docs or DevOps, now")
                Between(inset: Space.words)
                Button(action: showPackages) { line("Upgrade packages", "shippingbox", "Choose and merge updates") }.buttonStyle(Pressable())
                Between(inset: Space.words)
                row(.build, "Build an app", "hammer", "On a Simulator")
                Between(inset: Space.words)
                row(.simulator, "New simulator", "iphone.gen3.badge.play", "iPhone, iPad, TV, Watch or Vision")
            }
            .rows()
        }
    }

    private func row(_ kind: Draft.Kind, _ title: LocalizedStringResource, _ symbol: String, _ detail: LocalizedStringResource) -> some View {
        NavigationLink(value: kind) { line(title, symbol, detail) }.buttonStyle(Pressable())
    }

    private func line(_ title: LocalizedStringResource, _ symbol: String, _ detail: LocalizedStringResource) -> some View {
        Row(title: Text(title), way: .on) { WorkIcon(symbol: symbol, tint: Hue.blue.tint, size: 40) } detail: { Text(detail).oneLine() } end: {} under: {}
    }

    @ViewBuilder
    private func form(_ kind: Draft.Kind) -> some View {
        switch kind {
        case .project: ProjectForm()
        case .task: TaskForm(project: draft.project)
        case .automation:
            // It fills itself in once, so it waits until there is something to fill it with.
            if let id = draft.automation, app.automation(id) == nil { Pending(trouble: app.automations.trouble, minHeight: 200).task { await app.readAutomations() } } else {
                AutomationForm(automation: draft.automation.flatMap(app.automation), start: draft.start)
            }
        case .run: RunForm(project: draft.project)
        case .build: BuildForm(app: draft.app, simulator: draft.simulator)
        case .simulator: SimulatorForm()
        }
    }

    private func showPackages() { leave(to: .topic(.packages, project: draft.project)) }

    private func leave(to place: Place) {
        dismiss()
        app.paths[app.tab, default: []].append(place)
    }
}

/// The frame of a form, with the button that does it.
struct DraftForm<Choice: View, Content: View>: View {
    var title: LocalizedStringResource
    /// What the button says.
    var action: LocalizedStringResource
    var symbol = "checkmark"
    var canSend: Bool
    var send: () async throws -> Void
    @ViewBuilder var content: Content
    /// What it is for, where one of several is chosen.
    @ViewBuilder var choice: Choice
    @State private var isSending = false
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isFirst) private var isFirst
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        SheetPage(Text(title), leaves: isFirst ? .cancel : nil, spacing: 18) {
            if let problem { Sign(Text(verbatim: problem), "exclamationmark.triangle", .red).font(.app(.footnote)) }
            content
        } choice: {
            choice
        } action: {
            Button { Task { await go() } } label: { Label { Text(action) } icon: { Image(systemName: symbol) } }.disabled(!canSend || isSending).tint(theme.accent).keyboardShortcut(.return, modifiers: .command)
        }
    }

    private func go() async {
        isSending = true
        defer { isSending = false }
        problem = await whyRefused(send)
        if problem == nil { dismiss() }
    }
}

extension DraftForm where Choice == EmptyView {
    init(title: LocalizedStringResource, action: LocalizedStringResource, symbol: String = "checkmark", canSend: Bool, send: @escaping () async throws -> Void, @ViewBuilder content: () -> Content) {
        self.init(title: title, action: action, symbol: symbol, canSend: canSend, send: send, content: content) { EmptyView() }
    }
}

extension EnvironmentValues {
    /// The first page of a sheet, and not one that another led to.
    @Entry var isFirst = false
}

/// A line of a form where one of several things is chosen.
struct ChoiceLine<Value: Hashable, Options: View>: View {
    var title: LocalizedStringResource
    /// What is chosen now.
    var words: String
    /// What the chosen one is known by, for its mark.
    var tech = ""
    @Binding var selection: Value
    @ViewBuilder var options: Options
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Menu {
            // The line says already what it is.
            Picker(selection: $selection) { options } label: { Text(title) }.labelsVisibility(.hidden)
        } label: {
            HStack(spacing: 10) {
                Text(title).font(.app(.callout)).foregroundStyle(theme.secondaryInk)
                Spacer(minLength: 8)
                if let tech = Tech(tech) { TechMark(tech: tech) }
                Text(verbatim: words).font(.app(.callout, .semibold)).foregroundStyle(theme.ink).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.app(.caption)).foregroundStyle(theme.secondaryInk)
            }
            .padding(.horizontal, Space.margin).frame(minHeight: Ground.plain).contentShape(.rect)
        }
    }
}
