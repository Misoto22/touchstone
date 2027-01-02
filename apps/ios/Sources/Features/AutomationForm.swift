import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Where an automation is written: what, when, where, and who works.
struct AutomationForm: View {
    /// Nil for a new one.
    var automation: Automation?
    var start: StartingPoint?
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @State private var name: String
    @State private var text: String
    @State private var when: AutomationWhen
    @State private var condition: String
    @State private var machine: String?
    @State private var spot: NewSession.Spot?
    @State private var isApart: Bool
    @State private var type: String
    @State private var scope: String
    @State private var manner: Manner?
    /// What the starting point says of it, until there is a manner to put it into.
    @State private var mode: MannerMode?
    @State private var picksSpot = false
    @FocusState private var isWriting: Bool

    init(automation: Automation?, start: StartingPoint?) {
        (self.automation, self.start) = (automation, start)
        let wish = automation?.wish
        _name = State(initialValue: automation?.name ?? start.map { String(localized: $0.title) } ?? "")
        _text = State(initialValue: wish?.text ?? start.map { String(localized: $0.text) } ?? "")
        _when = State(initialValue: automation?.when ?? start?.when ?? AutomationWhen(kind: .daily, hour: 9, minute: 0, day: 1, cron: "", most: 3))
        _condition = State(initialValue: automation?.condition ?? start?.condition ?? "")
        _machine = State(initialValue: automation?.machine)
        _spot = State(initialValue: wish.map { $0.repository.isEmpty ? .folder($0.folder) : .repository($0.repository) })
        _isApart = State(initialValue: wish?.apart ?? start?.isApart ?? true)
        _type = State(initialValue: wish?.work?.type ?? start?.type ?? "")
        _scope = State(initialValue: wish?.work?.scope ?? "")
        _manner = State(initialValue: wish.map { Manner(provider: $0.provider, name: $0.name, effort: $0.effort, mode: $0.mode) })
        _mode = State(initialValue: start?.mode)
    }

    private var place: TalksPlace? {
        let all = app.talks.value?.environments ?? []
        return all.first { $0.machine == machine } ?? all.first(where: \.isHere) ?? all.first
    }

    private var folder: TalksPlaceFolder? { if case .folder(let path) = spot { place?.folders.first { $0.folder == path } } else { nil } }
    private var spotName: String? {
        switch spot {
        case .folder(let path): folder?.name ?? path.split(separator: "/").last.map(String.init)
        case .repository(let name): name.split(separator: "/").last.map(String.init)
        case nil: nil
        }
    }

    private var rules: Rules? { spotName.flatMap { name in app.project(called: name).flatMap { app.conventions.value?.projects[$0.name] } } ?? app.conventions.value?.common }
    private var types: [String] { rules?.types ?? ["feat", "fix"] }
    private var now: Manner {
        var manner = manner ?? place?.usual ?? Manner(provider: "claude", name: "", effort: "", mode: .edits)
        if let mode { manner.mode = mode }
        return manner
    }

    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool {
        !words.isEmpty && place != nil && spot != nil && (when.kind != .cron || when.cron.split(separator: " ").count == 5) && (when.kind != .failure || { if case .repository = spot { true } else { repository != nil } }()) && !(isApart && rules?.scope == .required && scope.isEmpty)
    }

    var body: some View {
        DraftForm(title: automation == nil ? "New automation" : "Edit automation", action: automation == nil ? "Create" : "Save", canSend: canSend, send: keep) {
            VStack(alignment: .leading, spacing: 10) {
                TextField("What is to be done?", text: $text, axis: .vertical).font(.app(.body)).foregroundStyle(theme.ink).lineLimit(4...12).focused($isWriting).writing()
                if automation == nil, text.isEmpty { starts.transition(.opacity) }
            }
            .animation(Moves.room, value: text.isEmpty)
            WhenChoice(when: $when)
            if let place { placed(place) } else { Pending(trouble: app.talks.trouble, minHeight: 120) }
        } choice: {
            HStack(spacing: 6) {
                ModeChip(mode: part(\.mode))
                ModelChip(providers: app.providers.value ?? [], place: place, provider: part(\.provider), name: part(\.name), effort: part(\.effort))
            }
        }
        .interactiveDismissDisabled(automation == nil && start == nil && !text.isEmpty)
        .task {
            if text.isEmpty { isWriting = true }
            if app.talks.value == nil { await app.readTalks() }
            if app.providers.value == nil { await app.readProviders() }
            if app.conventions.value == nil { await app.readConventions() }
        }
    }

    private var starts: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(StartingPoint.allCases) { start in
                    Button { take(start) } label: { ChipFace(words: Text(start.title)) { Image(systemName: start.symbol) } }.buttonStyle(.plain)
                }
            }
        }
        // Where a chip has no ground of its own, its words stand on the line of the others.
        .padding(.leading, Ground.press > 0 ? 0 : -11).scrollIndicators(.never).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private func take(_ start: StartingPoint) {
        withAnimation(Moves.room) {
            (name, text, when) = (String(localized: start.title), String(localized: start.text), start.when)
            (condition, isApart, mode, type) = (start.condition, start.isApart, start.mode, start.type)
        }
    }

    private func placed(_ place: TalksPlace) -> some View {
        VStack(spacing: 0) {
            FormLine("Name") { TextField("After its first words", text: $name).textFieldStyle(.plain).multilineTextAlignment(.trailing).fontWeight(.semibold) }
            Between()
            ChoiceLine(title: "Machine", words: place.name, selection: Binding { place.machine } set: { choose($0) }) { ForEach(app.talks.value?.environments ?? []) { Text(verbatim: $0.name).tag($0.machine) } }
            Between()
            Button { picksSpot = true } label: {
                FormLine("Project") {
                    if let spotName { TalkTile(name: folder?.project ?? spotName, size: 18) }
                    (spotName.map { Text(verbatim: $0) } ?? Text("Choose a project")).fontWeight(.semibold).foregroundStyle(spot == nil ? theme.accent : theme.ink).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.app(.caption)).foregroundStyle(theme.secondaryInk)
                }
            }
            .buttonStyle(Pressable()).choosing($picksSpot) { SpotPicker(place: place, spot: $spot) }
            Between()
            Toggle(isOn: $isApart.animation(Moves.room)) { Text("Its own branch and folder").font(.app(.callout)).foregroundStyle(theme.secondaryInk) }
                .tint(theme.accent).padding(.horizontal, Space.margin).frame(minHeight: Ground.plain)
            if isApart {
                Between()
                ChoiceLine(title: "Type", words: chosenType, selection: Binding { chosenType } set: { type = $0 }) { ForEach(types, id: \.self) { Text(verbatim: $0).tag($0) } }
                if rules?.scope == .required {
                    Between()
                    FormLine("Scope") { TextField("Scope", text: $scope).textFieldStyle(.plain).multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled().fontWeight(.semibold) }
                }
            }
            Between()
            FormLine("Only if") {
                TextField("A command that has to succeed first", text: $condition).textFieldStyle(.plain).multilineTextAlignment(.trailing).font(condition.isEmpty ? .app(.callout) : .code(.footnote)).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        }
        .rows()
    }

    /// That of the folder, where it belongs to a project that is known.
    private var repository: String? { spotName.flatMap { name in app.workplaces.first { $0.repository.name.lowercased() == name.lowercased() }?.repository.repository } }

    private var chosenType: String { types.contains(type) ? type : types.first { $0 == "feat" } ?? types.first ?? "feat" }

    private func part<Value>(_ path: WritableKeyPath<Manner, Value>) -> Binding<Value> {
        Binding { now[keyPath: path] } set: { value in
            var next = now
            next[keyPath: path] = value
            (manner, mode) = (next, nil)
        }
    }

    private func choose(_ id: String) {
        // The same project is mostly there as well.
        let name = spotName
        machine = id
        guard case .folder = spot else { return }
        spot = app.talks.value?.environments.first { $0.machine == id }?.folders.first { $0.isMain && $0.name == name }.map { .folder($0.folder) }
    }

    private func keep() async throws {
        guard let place, let spot else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines), manner = now
        var wish = Opening(text: words, mode: manner.mode, name: manner.name, effort: manner.effort, chrome: automation?.wish.chrome ?? false, provider: manner.provider)
        switch spot {
        // What fails is on GitHub, and is mended on a branch of its own.
        case .folder(let path): if when.kind == .failure, let repository { wish.repository = repository } else { wish.folder = path }
        case .repository(let repository): wish.repository = repository
        }
        if isApart || when.kind == .failure { (wish.apart, wish.work) = (true, .init(type: chosenType, scope: rules?.scope == .required ? scope : automation?.wish.work?.scope ?? "", topic: name.isEmpty ? String(words.prefix(50)) : name)) }
        try await app.automate(.keepAutomation(id: automation?.id ?? "", plan: AutomationPlan(name: name, when: when, machine: place.machine, wish: wish, condition: condition.trimmingCharacters(in: .whitespacesAndNewlines))))
    }
}

/// How often, and then only what is still open.
private struct WhenChoice: View {
    @Binding var when: AutomationWhen
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Pills(selection: $when.kind, choices: AutomationWhenKind.allCases.map { .init(value: $0, name: Text($0.title)) }) { _ in EmptyView() }
            HStack(spacing: 6) {
                switch when.kind {
                case .hourly:
                    Text("At minute").foregroundStyle(theme.secondaryInk).fixedSize()
                    minutes.boxed()
                case .daily, .weekdays: clock
                case .failure:
                    Text("At most").foregroundStyle(theme.secondaryInk).fixedSize()
                    Menu { Picker("At most", selection: $when.most) { ForEach([1, 2, 3, 5, 10, 20], id: \.self) { Text($0, format: .number).tag($0) } } } label: { Text(when.most, format: .number).contentTransition(.numericText()).part() }.boxed()
                    Text("a day, each with a pull request").foregroundStyle(theme.secondaryInk).lineLimit(1)
                case .weekly:
                    Menu {
                        Picker("Weekday", selection: $when.day) { ForEach(1...7, id: \.self) { Text(verbatim: AutomationWhen.name(of: $0)).tag($0) } }
                    } label: { Text(verbatim: AutomationWhen.name(of: when.day)).contentTransition(.opacity).part() }
                    .accessibilityLabel(Text("Weekday")).boxed()
                    clock
                case .cron:
                    TextField("0 9 * * 1-5", text: $when.cron).textFieldStyle(.plain).font(.code(.callout)).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .padding(.horizontal, 8).frame(width: 190).boxed()
                    Text("minute, hour, day, month, weekday").foregroundStyle(theme.secondaryInk).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .font(.app(.footnote)).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).id(when.kind).transition(.opacity)
        }
        .animation(Moves.choice, value: when.kind)
    }

    @ViewBuilder private var clock: some View {
        Text("At").foregroundStyle(theme.secondaryInk).fixedSize()
        HStack(spacing: 0) {
            Menu {
                Picker("Hour", selection: $when.hour) { ForEach(0..<24, id: \.self) { Text(verbatim: AutomationWhen.clock($0, 0)).tag($0) } }
            } label: { Text(verbatim: two(when.hour)).contentTransition(.numericText()).part() }
            .accessibilityLabel(Text("Hour"))
            Text(verbatim: ":").foregroundStyle(theme.secondaryInk).fixedSize().accessibilityHidden(true)
            minutes
        }
        .boxed()
    }

    private var minutes: some View {
        Menu {
            Picker("Minute", selection: $when.minute) { ForEach(Set(stride(from: 0, to: 60, by: 5)).union([when.minute]).sorted(), id: \.self) { Text(verbatim: two($0)).tag($0) } }
        } label: { Text(verbatim: two(when.minute)).contentTransition(.numericText()).part() }
        .accessibilityLabel(Text("Minute"))
    }

    private func two(_ number: Int) -> String { number.formatted(.number.precision(.integerLength(2))) }
}

extension View {
    /// What is touched to choose it, such as the hour.
    fileprivate func part() -> some View { modifier(Part()) }
    /// A thin line round what can be set.
    fileprivate func boxed() -> some View { modifier(Boxed()) }
}

private struct Part: ViewModifier {
    @Environment(\.misotoTheme) private var theme
    func body(content: Content) -> some View { content.font(.app(.callout, .semibold).monospacedDigit()).foregroundStyle(theme.ink).lineLimit(1).fixedSize().padding(.horizontal, 8).frame(minHeight: Ground.button).contentShape(.rect) }
}

private struct Boxed: ViewModifier {
    @Environment(\.misotoTheme) private var theme
    func body(content: Content) -> some View {
        // As wide as what is in it: a menu tells a row less than it needs.
        content.padding(.horizontal, 3).frame(minHeight: Ground.button).fixedSize().overlay { RoundedRectangle(cornerRadius: Ground.corner, style: .continuous).strokeBorder(theme.hairline, lineWidth: 1).allowsHitTesting(false) }
    }
}

/// A line of a form that is filled in where it stands.
private struct FormLine<Value: View>: View {
    var title: LocalizedStringResource
    @ViewBuilder var value: Value
    @Environment(\.misotoTheme) private var theme

    init(_ title: LocalizedStringResource, @ViewBuilder value: () -> Value) { (self.title, self.value) = (title, value()) }

    var body: some View {
        HStack(spacing: 10) {
            Text(title).foregroundStyle(theme.secondaryInk).fixedSize()
            HStack(spacing: 10) { value }.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.app(.callout)).padding(.horizontal, Space.margin).frame(minHeight: Ground.plain).contentShape(.rect)
    }
}
