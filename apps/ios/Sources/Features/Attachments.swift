import MisotoMotion
import MisotoTheme
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Pictures and files that go along with what is said. Each is on its way as soon as it is chosen.
@MainActor @Observable
final class Attachments {
    struct Item: Identifiable {
        enum State { case going, there(String), failed }

        let id = UUID()
        var name: String
        var picture: CGImage?
        var state = State.going
    }

    private(set) var items: [Item] = []
    var problem: String?
    /// Small ones of what was sent, by the name it has there, until the app is closed.
    private(set) static var sent: [String: CGImage] = [:]

    static let most = 10
    private static let bytes = 12_000_000

    var isGoing: Bool { items.contains { if case .going = $0.state { true } else { false } } }
    var given: [String] { items.compactMap { if case .there(let word) = $0.state { word } else { nil } } }

    func add(photo data: Data, _ client: Client?) async {
        // Larger than this no model looks at it.
        guard let picture = Pixels.read(data, most: 2048), let photo = Pixels.jpeg(picture) else {
            problem = String(localized: "This file could not be read.")
            return
        }
        await send("photo-\(UUID().uuidString.prefix(6).lowercased()).jpg", photo, Pixels.read(photo, most: 240), client)
    }

    func add(_ file: URL, _ client: Client?) async {
        let isOpened = file.startAccessingSecurityScopedResource()
        defer { if isOpened { file.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
            problem = String(localized: "This file could not be read.")
            return
        }
        if UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) == true { return await add(photo: data, client) }
        await send(file.lastPathComponent, data, nil, client)
    }

    func remove(_ id: UUID) { withAnimation(Moves.room) { items.removeAll { $0.id == id } } }
    func clear() { withAnimation(Moves.room) { items = [] } }

    private func send(_ name: String, _ data: Data, _ picture: CGImage?, _ client: Client?) async {
        guard items.count < Self.most, data.count <= Self.bytes, let client else {
            problem = items.count < Self.most ? String(localized: "This file is larger than 12 MB.") : String(localized: "Ten at once are the most.")
            return
        }
        let item = Item(name: name, picture: picture)
        withAnimation(Moves.room) { items.append(item) }
        let word = try? await client.perform(.sendAlong(name: name, data: data)).id
        guard let at = items.firstIndex(where: { $0.id == item.id }) else { return }
        withAnimation(Moves.room) { items[at].state = word.map { .there($0) } ?? .failed }
        if let picture { Self.sent[name] = picture }
    }
}

/// What will go along, over the words.
struct AttachmentStrip: View {
    var attachments: Attachments

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(attachments.items) { item in
                    AttachmentTile(name: item.name, picture: item.picture)
                        .opacity(isThere(item) ? 1 : 0.5)
                        .overlay {
                            switch item.state {
                            case .going: Spinner(size: 24)
                            case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Hue.red.words).accessibilityLabel(Text("Did not go in"))
                            case .there: EmptyView()
                            }
                        }
                        .overlay(alignment: .topTrailing) { RemoveMark { attachments.remove(item.id) } }
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func isThere(_ item: Attachments.Item) -> Bool { if case .there = item.state { true } else { false } }
}

/// One of them: the picture itself, or what kind of file it is.
struct AttachmentTile: View {
    var name: String
    var picture: CGImage?
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Group {
            if let picture { Image(picture).resizable().scaledToFill().frame(width: 76, height: 76) } else {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: isPicture ? "photo" : "doc.text").foregroundStyle(Hue.blue.words)
                    Text(verbatim: name).font(.app(.caption, .medium, most: 1.3)).foregroundStyle(theme.ink).lineLimit(2).truncationMode(.middle)
                }
                .padding(10).frame(width: 120, height: 76, alignment: .topLeading).background(theme.ink.opacity(0.06))
            }
        }
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .accessibilityElement().accessibilityLabel(Text(verbatim: name))
    }

    private var isPicture: Bool { UTType(filenameExtension: (name as NSString).pathExtension)?.conforms(to: .image) == true }
}

/// Where they come from: the camera, the photos or the files of this phone.
struct AttachMenu: View {
    var attachments: Attachments
    var chrome: Binding<Bool>?
    var kit: KitChoice?
    @Environment(AppModel.self) private var app
    @State private var showsPhotos = false
    @State private var showsFiles = false
    @State private var showsCamera = false
    @State private var showsKit = false
    @State private var chosen: [PhotosPickerItem] = []
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Menu {
            if Camera.isThere { Button("Camera", systemImage: "camera") { showsCamera = true } }
            Button("Photos", systemImage: "photo.on.rectangle") { showsPhotos = true }
            Button("Files", systemImage: "folder") { showsFiles = true }
            if let chrome {
                // Its mark has its colour only while the agent may use it, which is seen before the tick is.
                Section { Toggle(isOn: chrome.animation(Moves.choice)) { Label { Text(verbatim: "Chrome") } icon: { ChromeMark(isOn: chrome.wrappedValue) } }.toggleStyle(.inMenu) }
            }
            if kit != nil { Section { Button("Skills and MCP", systemImage: "puzzlepiece.extension") { showsKit = true } } }
        } label: {
            RoundMark(symbol: "plus")
        }
        .menuOrder(.fixed).accessibilityLabel(Text("Attach")).accessibilityIdentifier("attach")
        .sheet(isPresented: $showsKit) { if let kit { KitSheet(choice: kit).asSheet() } }
        .photosPicker(isPresented: $showsPhotos, selection: $chosen, maxSelectionCount: Attachments.most, matching: .images)
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard let files = try? result.get() else { return }
            Task { for file in files { await attachments.add(file, app.client) } }
        }
        .fullScreenCover(isPresented: $showsCamera) { Camera { photo in Task { await attachments.add(photo: photo, app.client) } }.ignoresSafeArea() }
        .onChange(of: chosen) {
            let items = chosen
            guard !items.isEmpty else { return }
            chosen = []
            Task {
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self) { await attachments.add(photo: data, app.client) }
                }
            }
        }
    }
}

private struct ChromeMark: View {
    var isOn: Bool

    var body: some View {
        if let tech = Tech("chrome") {
            // A menu of iOS draws nothing but a plain picture.
            if Keyboard.isReal { TechMark(tech: tech, size: 16).saturation(isOn ? 1 : 0) } else { tech.image }
        }
    }
}

/// A quiet round button at the foot of a composer.
struct RoundMark: View {
    var symbol: String
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Image(systemName: symbol).font(.system(size: Ground.button * 0.44, weight: Ground.strong)).foregroundStyle(theme.ink).contentTransition(.symbolEffect(.replace))
            .frame(width: Ground.button, height: Ground.button).background(theme.ink.opacity(Ground.press), in: .circle)
            .frame(width: min(Ground.reach, 40), height: Ground.reach).contentShape(.rect)
    }
}
