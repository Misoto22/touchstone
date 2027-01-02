import MisotoMotion
import MisotoTheme
import SwiftUI

/// A file by its name, with what was read of it before.
struct FilePlace: View {
    var key: FileKey
    var line: Int?
    @Environment(AppModel.self) private var app

    var body: some View {
        let file = app.files.file(key)
        FilePage(file: file, line: line).id(ObjectIdentifier(file))
            .onChange(of: file.key, initial: true) { app.files.settle(file, askedAs: key) }
            .onDisappear { app.files.leave(key) }
    }
}

/// One file: to look at as what it is, to read as it is written, and to write in.
struct FilePage: View {
    var file: OpenFile
    var line: Int?
    /// How it is looked at.
    enum Face: Hashable { case shown, source, both }

    @State private var chosen: Face?
    @State private var desk = TextDesk()
    /// On a phone a tap is to read, and writing begins with a button.
    @State private var isWriting = Keyboard.isReal
    @State private var runs = false
    @State private var showsBoth = false
    @State private var problem: String?
    @State private var shared: SharedFile?
    @State private var asksForLine = false
    @State private var number = ""
    @State private var width: CGFloat = 0
    @AppStorage("files.wraps") private var wraps = false
    @AppStorage("files.split") private var off = 0.0
    @Environment(\.way) private var way
    @Environment(\.scenePhase) private var phase
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    private var kind: FileKind { file.about?.kind ?? .text }
    private var hasFaces: Bool { file.text != nil && [.markdown, .page, .drawing, .table, .data].contains(kind) }
    /// Side by side needs a window, and something that is worth to be seen while it is written.
    private var canSplit: Bool { Keyboard.isReal && width >= 760 && [.markdown, .page, .drawing].contains(kind) }
    private var face: Face {
        let face = chosen ?? (hasFaces && line == nil ? .shown : .source)
        return face == .both && !canSplit ? .source : face
    }
    private var search: PageSearch? { kind == .pdf || showsText ? desk.search : nil }
    private var showsText: Bool { file.text != nil && (!hasFaces || face != .shown) && !showsBoth }

    var body: some View {
        VStack(spacing: 0) {
            if file.about != nil { head }
            // It takes its own room, so that the first lines are not under it.
            if let search, search.isOpen { SearchStrip(search: search).padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 4).frame(maxWidth: .infinity, alignment: .trailing).transition(.move(edge: .top).combined(with: .opacity)).zIndex(-1) }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .atFoot { if file.isEdited { foot.transition(.move(edge: .bottom).combined(with: .opacity)) } }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(Ground.paper).animation(Moves.room, value: file.isBehind).animation(Moves.choice, value: face)
        .named(Text(verbatim: file.key.name)).toolbarTitleDisplayMode(.inline).toolbarBackgroundVisibility(.hidden, for: .automatic)
        .toolbar {
            if !Keyboard.isReal, showsText, file.isWritable { BarItem { Button(isWriting ? "Done" : "Edit", systemImage: isWriting ? "checkmark" : "pencil") { isWriting.toggle() } } }
            BarItem { if file.about != nil { more } }
        }
        .background { keys }
        .refusal($problem).shares($shared)
        .asksFor(Text("Go to line"), isPresented: $asksForLine, note: Text("1 to \(desk.lines)")) { TextField("Line", text: $number).keyboardType(.numberPad) } answers: {
            Button("Go") { if let line = Int(number) { desk.go(to: line) } }
        }
        .keepsReading(every: { app.isBusy(file.key.of) ? 10 : 60 }) { await file.read(app.client) }
        .onAppear { desk.wanted = line }
        .onChange(of: line) { if let line { chosen = .source; desk.go(to: line) } }
        .onChange(of: file.isWritable && isWriting, initial: true) { desk.allowReplacing(file.isWritable && isWriting) }
        .onChange(of: file.isBehind) { if !file.isBehind { withAnimation(Moves.room) { showsBoth = false } } }
        .onChange(of: phase) { if phase != .active { file.settle() } }
        .onChange(of: face) { file.settle() }
        .onDisappear { file.settle() }
    }

    // MARK: above it

    private var head: some View {
        HStack(spacing: 10) {
            Button { app.files.folder(file.key.of).lead(to: file.key.path); showFolder() } label: {
                Label { Text(verbatim: folder).lineLimit(1).truncationMode(.head) } icon: { Image(systemName: "folder") }
                    .labelIconToTitleSpacing(6).font(.app(.footnote)).foregroundStyle(theme.secondaryInk).frame(minHeight: Ground.touch).contentShape(.rect)
            }
            .buttonStyle(.plain).help(Text("Show it among the files"))
            if let about = file.about, width > 360 { Text("\(size(Double(about.size))) · \(ago(about.changed, at: .now))").font(.app(.caption)).foregroundStyle(theme.colors.tertiaryInk).lineLimit(1).fixedSize() }
            Spacer(minLength: 4)
            if hasFaces, !showsBoth { Faces(face: Binding { face } set: { chosen = $0 }, canSplit: canSplit) }
        }
        .padding(.horizontal, Space.margin).frame(height: 44).overlay(alignment: .bottom) { theme.hairline.frame(height: 1) }
    }

    /// The one it lies in. At the top, that is the folder of all.
    private var folder: String {
        let way = file.key.path.split(separator: "/").dropLast().joined(separator: "/")
        return way.isEmpty ? file.about.map { URL(filePath: String($0.place.dropLast(file.key.path.count))).lastPathComponent } ?? "" : way
    }

    private func showFolder() {
        let place = Place.files(file.key.of)
        if let at = app[way].lastIndex(of: place) { app[way].removeSubrange((at + 1)...) } else if way.isPane { app[way] = [place] } else { app[way].append(place) }
    }

    // MARK: what is in it

    @ViewBuilder
    private var content: some View {
        if let about = file.about {
            if about.isHeld { held } else if showsBoth { TwoVersions(own: file.words, other: file.text?.text ?? "") } else if let share = file.share, file.text == nil, file.data.isEmpty { coming(share, about) } else if file.isHeldBack { large(about) } else {
                switch kind {
                case .pdf: PagesFace(data: file.data, search: desk.search)
                case .picture: ImageFace(data: file.data, name: file.key.name)
                case .film, .sound: PassedFace(data: file.data, name: file.key.name, isPlayed: true)
                case .office where !about.isText: PassedFace(data: file.data, name: file.key.name, isPlayed: false)
                case .drawing where !about.isText: WebStage(key: file.key, isDrawing: true, runs: false, data: file.data)
                case .other: other(about)
                default: text
                }
            }
        } else if !file.places.isEmpty { several } else { Pending(trouble: file.trouble, minHeight: 240).frame(maxHeight: .infinity) }
    }

    @ViewBuilder
    private var text: some View {
        if !hasFaces || face == .source { source } else if face == .both {
            HStack(spacing: 0) {
                // Kept as how far it is from the middle, so that it fits every width.
                source.frame(width: max(min(width / 2 + off, width - 280), 280))
                    .gripped(at: .trailing, width: $off, in: -(width / 2 - 280)...(width / 2 - 280), usual: 0).zIndex(1)
                theme.hairline.frame(width: 1)
                shown.frame(maxWidth: .infinity)
            }
        } else { shown.transition(.opacity) }
    }

    private var source: some View {
        VStack(spacing: 0) {
            TextGlass(file: file, desk: desk, edition: file.edition, isWritten: file.isWritable && isWriting, wraps: wraps || kind == .markdown || codeLanguage(name: file.key.path) == nil)
            if !file.isWhole { rest } else if file.text?.isWhole == false { aside("It is not written in UTF-8, and can only be read here") }
        }
    }

    @ViewBuilder
    private var shown: some View {
        switch kind {
        case .markdown: MarkdownFace(key: file.key, words: file.words).opensFiles(of: file.key.of)
        case .page:
            VStack(spacing: 0) {
                scripts
                WebStage(key: file.key, words: file.words, runs: runs)
            }
        case .drawing: WebStage(key: file.key, words: file.words, isDrawing: true, runs: false)
        case .table:
            TableFace(words: file.words, isTabbed: file.key.path.lowercased().hasSuffix(".tsv"))
            if !file.isWhole { rest }
        case .data: DataFace(words: file.words)
        default: EmptyView()
        }
    }

    /// Nothing of a page runs by itself.
    private var scripts: some View {
        HStack(spacing: 8) {
            Image(systemName: runs ? "play.circle" : "shield").foregroundStyle(runs ? Hue.amber.words : theme.secondaryInk)
            Text(runs ? "Its scripts run, without a network" : "Shown without its scripts, and without a network").foregroundStyle(theme.secondaryInk).lineLimit(1)
            Spacer(minLength: 8)
            Button(runs ? "Stop scripts" : "Run scripts") { withAnimation(Moves.choice) { runs.toggle() } }.buttonStyle(.quiet)
        }
        .font(.app(.footnote, .medium)).padding(.horizontal, Space.margin).frame(height: 40).overlay(alignment: .bottom) { theme.hairline.frame(height: 1) }
    }

    private var rest: some View {
        HStack(spacing: 12) {
            Text("This is only its beginning").foregroundStyle(theme.secondaryInk)
            Spacer(minLength: 0)
            Act("Show more", symbol: "arrow.down") { await file.read(app.client, isMore: true) }.buttonStyle(.quiet)
        }
        .font(.app(.footnote, .medium)).padding(.horizontal, Space.margin).frame(height: 44).overlay(alignment: .top) { theme.hairline.frame(height: 1) }
    }

    private func aside(_ words: LocalizedStringKey) -> some View {
        Text(words).font(.app(.footnote)).foregroundStyle(theme.secondaryInk).frame(maxWidth: .infinity).frame(height: 36).overlay(alignment: .top) { theme.hairline.frame(height: 1) }
    }

    // MARK: what is shown in its place

    private var held: some View {
        EmptyScene { Label { Text("This file often holds a secret") } icon: { Image(systemName: "key") } } words: { Text("Such as a password or a key. It is shown to you alone, and nothing of it is kept on this device.") } actions: {
            Act("Show it", symbol: "eye") { await file.mean(app.client) }.buttonStyle(.prominent)
        }
        .frame(maxHeight: .infinity)
    }

    private func coming(_ share: Double, _ about: FileAbout) -> some View {
        VStack(spacing: 14) {
            Spinner()
            Text("\(size(Double(about.size) * share)) of \(size(Double(about.size)))").font(.app(.footnote)).monospacedDigit().foregroundStyle(theme.secondaryInk)
        }
        .frame(maxHeight: .infinity)
    }

    private func large(_ about: FileAbout) -> some View {
        EmptyScene { Label { Text(verbatim: about.kindName) } icon: { Image(systemName: "shippingbox") } } words: { Text("It has \(size(Double(about.size))), and comes only when you want it.") } actions: {
            Act("Load it", symbol: "arrow.down.circle") { await file.read(app.client, isMore: true) }.buttonStyle(.prominent)
        }
        .frame(maxHeight: .infinity)
    }

    private func other(_ about: FileAbout) -> some View {
        EmptyScene { Label { Text(verbatim: about.kindName) } icon: { Image(systemName: "doc.zipper") } } words: { Text("There is nothing to show of it here. It has \(size(Double(about.size))).") } actions: {
            Act("Share", symbol: "square.and.arrow.up") { await share() }.buttonStyle(.prominent)
        }
        .frame(maxHeight: .infinity)
    }

    private var several: some View {
        ScrollView {
            RowSection("Several files are called so") {
                ForEach(file.places, id: \.self) { path in
                    Button { replace(with: path) } label: {
                        Row(title: Text(verbatim: FileKey(of: file.key.of, path: path).name), way: .on) { FileIcon(path: path) } detail: { Text(verbatim: path).oneLine() } end: {} under: {}
                    }
                    .buttonStyle(Pressable())
                }
            }
            .padding(Space.margin).frame(maxWidth: 760)
        }
        .clearsBar()
    }

    /// The question is answered, so that the way back does not lead to it.
    private func replace(with path: String) {
        let place = Place.file(file.key.of, path, line: line)
        if app[way].isEmpty { app[way] = [place] } else { app[way][app[way].count - 1] = place }
    }

    // MARK: what is done with it

    private var foot: some View {
        HStack(spacing: 10) {
            Image(systemName: file.isBehind ? "exclamationmark.triangle" : "pencil.line").foregroundStyle(file.isBehind ? Hue.amber.words : theme.secondaryInk)
            Text(file.isBehind ? "Somebody changed it since" : "Not saved").foregroundStyle(theme.ink).lineLimit(1)
            Spacer(minLength: 0)
            if showsBoth {
                Button("Take theirs") { file.discard() }.buttonStyle(.quiet)
                Act("Keep mine", symbol: "checkmark") { try await file.save(app.client, isChosen: true) }.buttonStyle(.prominent)
            } else {
                Act("Discard", symbol: "arrow.uturn.backward", role: .destructive, question: "Discard what you wrote?") { file.discard() }.buttonStyle(.quiet)
                Act(file.isBehind ? "Compare" : "Save", symbol: file.isBehind ? "rectangle.split.2x1" : "checkmark") { try await save() }.buttonStyle(.prominent)
            }
        }
        .labelStyle(.titleOnly).font(.app(.subheadline, .medium)).padding(.leading, Space.margin).padding(.trailing, 8).frame(minHeight: 48)
        .floats(in: .rect(cornerRadius: Ground.composer, style: .continuous)).frame(maxWidth: 520).padding(.horizontal, Space.gap).padding(.bottom, 8)
    }

    /// Where somebody else was there too, both are shown first.
    private func save() async throws {
        if !file.isBehind { try await file.save(app.client) }
        if file.isBehind { withAnimation(Moves.room) { showsBoth = true } }
    }

    /// For those who do not take the hand from the keys.
    private var keys: some View {
        ZStack {
            Button("Save") { Task { problem = await whyRefused(save) } }.savesWithKeys().disabled(!file.isEdited)
            Button("Find") { search?.open() }.findsWithKeys().disabled(search == nil)
        }
        .opacity(0).accessibilityHidden(true)
    }

    private var more: some View {
        Menu {
            if search != nil {
                Section {
                    Button("Find", systemImage: "magnifyingglass") { search?.open() }
                    if showsText {
                        Button("Go to line", systemImage: "arrow.right.to.line") { (number, asksForLine) = ("", true) }
                        if Keyboard.isReal { Toggle("Wrap lines", systemImage: "arrow.turn.down.left", isOn: $wraps).toggleStyle(.inMenu) }
                    }
                }
            }
            Section {
                if let talk = file.key.of.talk { Button("Add to the message", systemImage: "at") { app.mention(file.key.path, to: talk, from: way) } }
                Button("Copy path", systemImage: "document.on.document") { Clipboard.put(file.key.path) }
                // What is secret is not handed on from here.
                if file.about?.isHeld == false, !file.isMeant { Button("Share", systemImage: "square.and.arrow.up") { Task { await share() } } }
            }
            #if os(macOS)
                if let about = file.about, about.isOnThisMac(app.place(of: file.key.of)) {
                    Section {
                        Button("Open in its app", systemImage: "arrow.up.forward.app") { ThisSystem.open(URL(filePath: about.place)) }
                        Button("Show in Finder", systemImage: "folder") { ThisSystem.show(about.place) }
                    }
                }
            #endif
        } label: { Image(systemName: "ellipsis").accessibilityLabel(Text("More")) }
        .menuOrder(.fixed).accessibilityIdentifier("file menu")
    }

    private func share() async {
        if file.isHeldBack { await file.read(app.client, isMore: true) }
        if let made = await PassedOn.write(file.text == nil ? file.data : Data(file.words.utf8), file.key.name) { shared = SharedFile(url: made) }
    }
}

/// As what it is, as it is written, or both.
private struct Faces: View {
    @Binding var face: FilePage.Face
    var canSplit: Bool
    @Namespace private var space
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 2) {
            one(.shown, "Preview", "eye")
            one(.source, "Source code", "chevron.left.forwardslash.chevron.right")
            if canSplit { one(.both, "Side by side", "rectangle.split.2x1") }
        }
        .padding(2).background(theme.ink.opacity(0.05), in: .rect(cornerRadius: 8, style: .continuous))
    }

    private func one(_ value: FilePage.Face, _ name: LocalizedStringKey, _ symbol: String) -> some View {
        Button { withAnimation(Moves.choice) { face = value } } label: {
            Image(systemName: symbol).font(.app(.caption, .medium)).foregroundStyle(face == value ? theme.ink : theme.secondaryInk).frame(width: 34, height: 24)
                .background { if face == value { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Ground.paper).shadow(color: .black.opacity(0.12), radius: 1, y: 0.5).matchedGeometryEffect(id: "chosen", in: space) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(Text(name)).help(Text(name)).accessibilityAddTraits(face == value ? .isSelected : [])
    }
}
