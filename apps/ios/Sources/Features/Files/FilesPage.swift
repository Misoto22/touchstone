import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// The files of a folder that somebody works in: folder by folder, by name as one writes it, or only those that are different.
struct FilesPage: View {
    var of: FilesOf
    @Environment(\.way) private var way
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        @Bindable var folder = app.files.folder(of)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let tree = folder.tree {
                    head(tree, folder).padding(.horizontal, 8).padding(.bottom, 10)
                    ForEach(folder.rows, id: \.path) { row in
                        FileRow(row: row, isOpen: isOpen(row), isFlat: folder.isSought || folder.showsChanges) {
                            if row.isFolder { folder.turn(row.path) } else { app.open(FileKey(of: of, path: row.path), from: way) }
                        }
                        .menuAtPointer { FileActions(of: of, root: tree.root(), row: row) }
                        .transition(.opacity)
                    }
                    if folder.rows.isEmpty {
                        if folder.isSought { EmptyScene("No file is called so", systemImage: "magnifyingglass", description: Text("Part of a name is enough, or of the folder.")) } else { EmptyScene("There are no files here", systemImage: "folder") }
                    }
                    if tree.isCut(), !folder.showsChanges { Text("There are more files than can be listed").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).frame(maxWidth: .infinity).padding(.vertical, 12) }
                } else { Pending(trouble: folder.trouble, minHeight: 240) }
            }
            .padding(.top, 8).padding(.bottom, 32).frame(maxWidth: 896)
            // The ground of a row that is pointed at reaches 8 further out than its words, which stand in line with every other page.
            .padding(.horizontal, !Ground.isTable ? Space.margin : way.isPane ? 16 : 32).frame(maxWidth: .infinity)
        }
        .clearsBar().scrollDismissesKeyboard(.immediately).background(Ground.paper)
        .named("Files").toolbarTitleDisplayMode(.inline)
        .looksFor($folder.words, prompt: "File name")
        .keepsReading(every: { app.isBusy(of) ? 10 : 60 }) { await folder.read(app.client) }
    }

    /// It stands beside this page, or over it.
    private func isOpen(_ row: FileEntry) -> Bool {
        if !row.isFolder, case .file(of, let path, _) = app[app.filesPane(of: way) ?? way].last { path == row.path } else { false }
    }

    private func head(_ tree: FileTree, _ folder: FileFolder) -> some View {
        HStack(spacing: 12) {
            let branch = tree.branch()
            Label { Text(verbatim: branch.isEmpty ? URL(filePath: tree.root()).lastPathComponent : branch).lineLimit(1).truncationMode(.middle) } icon: { Image(systemName: branch.isEmpty ? "folder" : "arrow.triangle.branch") }
                .labelIconToTitleSpacing(6).font(.code(.footnote))
            Spacer(minLength: 0)
            if folder.changes > 0 {
                Toggle(isOn: Binding { folder.showsChanges } set: { isOn in withAnimation(Moves.room) { folder.showsChanges = isOn } }) { Text("\(folder.changes) changed") }.toggleStyle(OnlyThese())
            }
            Text("\(tree.count()) files").monospacedDigit()
        }
        .font(.app(.footnote, .medium)).foregroundStyle(theme.secondaryInk).frame(minHeight: Ground.touch)
    }
}

extension AppModel {
    /// Somebody works there now, and files may become others at any moment.
    func isBusy(_ files: FilesOf) -> Bool { talks.value?.sessions.contains { $0.isBusy && ($0.key == files.talk || files == .checkout(machine: $0.machine, folder: $0.folder)) } == true }
}

/// Something that is on or off, as small as the words beside it.
private struct OnlyThese: ToggleStyle {
    @Environment(\.misotoTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 5) {
                Circle().fill(Hue.amber.tint.ink).frame(width: 6, height: 6)
                configuration.label.contentTransition(.numericText())
            }
            .foregroundStyle(configuration.isOn ? theme.ink : theme.secondaryInk).padding(.horizontal, 9).frame(height: 24)
            .background(theme.ink.opacity(configuration.isOn ? 0.1 : 0), in: .capsule).overlay { Capsule().strokeBorder(theme.hairline) }
            .frame(minHeight: Ground.touch).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

/// A file or a folder, as far in as it lies.
private struct FileRow: View {
    var row: FileEntry
    var isOpen: Bool
    /// Without the folders above it, so that it says where it lies.
    var isFlat: Bool
    var press: () -> Void
    @State private var isOver = false
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let folder = row.path.dropLast(row.name.count), isGone = row.change == .gone
        Button(action: press) {
            HStack(spacing: 7) {
                Image(systemName: "chevron.right").font(.app(.caption2, .semibold)).foregroundStyle(theme.colors.tertiaryInk).rotationEffect(.degrees(row.isOpen ? 90 : 0)).opacity(row.isFolder ? 1 : 0).frame(width: isFlat ? 0 : 12)
                if row.isFolder { Image(systemName: row.isOpen ? "folder" : "folder.fill").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).frame(width: 18) } else { FileIcon(path: row.path, size: 24).frame(width: 18) }
                Text(verbatim: row.name).font(.app(.subheadline)).foregroundStyle(isGone ? theme.secondaryInk : row.change == .new && !row.isFolder ? Hue.green.words : theme.ink).strikethrough(isGone).layoutPriority(1)
                if isFlat, !folder.isEmpty { Text(verbatim: String(folder.dropLast())).font(.app(.caption)).foregroundStyle(theme.colors.tertiaryInk).truncationMode(.head) }
                Spacer(minLength: 4)
                if let change = row.change {
                    Circle().fill((change == .new ? Hue.green : change == .gone ? .red : .amber).tint.ink).frame(width: 6, height: 6).accessibilityLabel(change == .new ? Text("New file") : change == .gone ? Text("Deleted") : Text("Changed"))
                }
            }
            .lineLimit(1).padding(.leading, CGFloat(row.depth) * 16).padding(.horizontal, 8).frame(minHeight: Ground.isTable ? 28 : 44)
            .background(theme.ink.opacity(isOpen ? 0.08 : isOver ? 0.04 : 0), in: .rect(cornerRadius: 6, style: .continuous)).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(isGone).onHover { isOver = $0 }.accessibilityLabel(Text(verbatim: isFlat ? row.path : row.name))
        .accessibilityValue(row.isFolder ? row.isOpen ? Text("Open") : Text("Folded") : Text(verbatim: ""))
    }
}

/// What can be done with a line of the tree without opening it.
private struct FileActions: View {
    var of: FilesOf
    var root: String
    var row: FileEntry
    @Environment(\.way) private var way
    @Environment(AppModel.self) private var app

    var body: some View {
        if let talk = of.talk, row.change != .gone { Button("Add to the message", systemImage: "at") { app.mention(row.path, to: talk, from: way) } }
        Button("Copy path", systemImage: "document.on.document") { Clipboard.put(row.path) }
        Button("Copy whole path", systemImage: "document.on.document.fill") { Clipboard.put("\(root)/\(row.path)") }
    }
}

extension AppModel {
    /// Into the next message of a session, which is shown again where it lay under this page.
    func mention(_ path: String, to talk: TalkKey, from way: Way) {
        files.mentions[talk] = path
        // Beside the session, they stay where they are.
        guard !way.isPane || self[way].contains(.session(talk)) else { return }
        while let last = self[way].last, last != .session(talk) {
            guard self[way].contains(.session(talk)) else { return open(talk) }
            self[way].removeLast()
        }
    }
}

/// Above the field of a session: the way to its files.
struct FilesLink: View {
    var key: TalkKey
    @Environment(\.way) private var way
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Button { app.showFiles(of: .session(talk: key), from: way) } label: {
            Image(systemName: "folder").font(.app(.footnote, .medium)).foregroundStyle(theme.secondaryInk).frame(width: 16).padding(.horizontal, 12).frame(height: 32)
                .floats(in: .capsule).frame(minHeight: Ground.touch).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(Text("Files")).accessibilityIdentifier("files").help(Text("Files"))
    }
}

/// The checkouts of a project, each of which leads to its files.
struct ProjectFiles: View {
    var project: String
    @Environment(\.way) private var way
    @Environment(AppModel.self) private var app

    private struct Checkout: Identifiable {
        var place: TalksPlace
        var folder: TalksPlaceFolder
        var id: String { "\(place.machine) \(folder.folder)" }
    }

    var body: some View {
        let all = (app.talks.value?.environments ?? []).flatMap { place in place.folders.filter { $0.project == project && $0.isMain }.map { Checkout(place: place, folder: $0) } }
        ShortSection("Files", items: all, texts: { [$0.place.name, $0.folder.branch] }) { one in
            NavigationLink(value: Place.files(.checkout(machine: one.place.machine, folder: one.folder.folder))) {
                Row(title: Text(verbatim: one.place.name), way: .on) { WorkIcon(symbol: "folder", tint: Hue.gray.tint, size: Space.icon) } detail: { Text(verbatim: one.folder.branch).oneLine() } end: {} under: {}
            }
            .buttonStyle(Pressable())
        }
        .follows(.talks)
    }
}
