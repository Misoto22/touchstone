import AVKit
import MisotoTheme
import SwiftUI
import UniformTypeIdentifiers

/// A picture, as large as there is room. A press shows it over everything else.
struct ImageFace: View {
    var data: Data
    var name: String
    @State private var drawn: CGImage?
    @State private var isBroken = false
    @State private var isLarge = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        Group {
            if let drawn {
                let size = CGSize(width: drawn.width, height: drawn.height)
                Button { isLarge = true } label: {
                    Image(drawn).resizable().interpolation(.high).scaledToFit().frame(maxWidth: size.width / scale * (size.width < 200 ? 2 : 1), maxHeight: size.height / scale * (size.width < 200 ? 2 : 1)).contentShape(.rect)
                }
                .buttonStyle(.plain).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).transition(.opacity)
                .accessibilityLabel(Text("Image, \(drawn.width) by \(drawn.height)")).accessibilityHint(Text("Opens it large"))
                .fullScreenCover(isPresented: $isLarge) { PictureStage(picture: drawn, size: size, name: Text(verbatim: name)) { EmptyView() } }
            } else if isBroken { EmptyScene("This picture cannot be read", systemImage: "photo.badge.exclamationmark").frame(maxHeight: .infinity) } else { Color.clear }
        }
        .task(id: data) {
            let found = await Self.read(data)
            withAnimation(Moves.news) { (drawn, isBroken) = (found, found == nil) }
        }
    }

    @concurrent private static func read(_ data: Data) async -> CGImage? { Pixels.read(data, most: 4_000) }
}

/// What the system shows from a file of its own: films, sound and the papers of an office. The file is there for as long as the page is.
struct PassedFace: View {
    var data: Data
    var name: String
    var isPlayed: Bool
    @State private var file: URL?
    @State private var player: AVPlayer?

    var body: some View {
        Group {
            if let player { VideoPlayer(player: player) } else if let file, !isPlayed { QuickGlance(file: file) } else { Color.clear }
        }
        .task(id: data) {
            guard let made = await PassedOn.write(data, name) else { return }
            file = made
            if isPlayed { player = AVPlayer(url: made) }
        }
        .onDisappear {
            player?.pause()
            if let file { PassedOn.remove(file) }
        }
    }
}

/// Files that are handed to another program, in a folder that is emptied with each start of this app.
enum PassedOn {
    private static let folder: URL = {
        let folder = URL.temporaryDirectory.appending(path: "passed-on", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder)
        return folder
    }()

    @concurrent static func write(_ data: Data, _ name: String) async -> URL? {
        let place = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory), file = place.appending(path: name)
        do {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            try data.write(to: file, options: .completeFileProtectionUntilFirstUserAuthentication)
            return file
        } catch { return nil }
    }

    static func remove(_ file: URL) { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
}

extension FileAbout {
    /// As the system calls it, or only that it is no text.
    var kindName: String {
        let ending = URL(filePath: path).pathExtension
        return UTType(filenameExtension: ending).flatMap { $0.isDynamic ? nil : $0.localizedDescription } ?? String(localized: "Binary file")
    }
}
