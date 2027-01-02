import MisotoTheme
import SwiftUI

/// A page in Markdown as the app shows what an agent writes, with the pictures that lie beside it.
struct MarkdownFace: View {
    var key: FileKey
    var words: String
    @State private var parts: [MarkdownPart] = []
    @Environment(\.way) private var way
    @Environment(\.openURL) private var openURL
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    switch part {
                    case .words(let text): if let title = Self.title(text) { heading(title) } else { Prose(text) }
                    case .facts(let text): Text(verbatim: text).font(.code(.caption)).foregroundStyle(theme.secondaryInk).textSelection(.enabled).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(theme.ink.opacity(0.04), in: .rect(cornerRadius: 10, style: .continuous))
                    case .picture(let path, let name): MarkdownPicture(of: key.of, path: fileBeside(path: key.path, link: path), name: name)
                    }
                }
            }
            .padding(.horizontal, Ground.isTable ? 32 : Space.margin).padding(.top, 16).padding(.bottom, 48).frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
        .scrollIndicators(Ground.isTable ? .never : .automatic)
        .environment(\.openURL, OpenURLAction { url in
            // A link without an address of its own leads to a file beside this one.
            if url.scheme == nil || url.scheme == "file" {
                if let path = fileBeside(path: key.path, link: url.relativeString) { app.open(FileKey(of: key.of, path: path), from: way) }
            } else { openURL(url) }
            return .handled
        })
        .task(id: words) {
            let made = await Self.parts(of: words)
            if !Task.isCancelled { parts = made }
        }
    }

    /// The name of the whole page, and what comes under it.
    private struct Title { var name: String, rest: String }

    private static func title(_ text: String) -> Title? {
        guard text.hasPrefix("# ") else { return nil }
        let (line, rest) = text.firstIndex(of: "\n").map { (text[..<$0], text[$0...]) } ?? (text[...], "")
        return Title(name: String(line.dropFirst(2)), rest: rest.trimmingCharacters(in: .newlines))
    }

    private func heading(_ title: Title) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text((try? AttributedString(markdown: title.name)) ?? AttributedString(title.name)).font(Ground.lead).foregroundStyle(theme.ink).accessibilityAddTraits(.isHeader)
            if !title.rest.isEmpty { Prose(title.rest) }
        }
    }

    @concurrent private static func parts(of words: String) async -> [MarkdownPart] { markdownParts(text: words) }
}

/// A picture of the folder. One from the web is only named: to open a file asks nobody else for anything.
private struct MarkdownPicture: View {
    var of: FilesOf
    var path: String?
    var name: String
    @State private var drawn: CGImage?
    @State private var isMissing = false
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Group {
            if let drawn {
                Image(drawn).resizable().scaledToFit().frame(maxWidth: min(CGFloat(drawn.width) / (drawn.width > 900 ? 2 : 1), 720)).clipShape(.rect(cornerRadius: 8, style: .continuous)).transition(.opacity)
                    .accessibilityLabel(Text(verbatim: name)).accessibilityAddTraits(.isImage)
            } else if let path, path.lowercased().hasSuffix(".svg") {
                WebStage(key: FileKey(of: of, path: path), isDrawing: true, runs: false).frame(height: 180)
            } else if path == nil || isMissing {
                Label { Text(verbatim: name.isEmpty ? String(localized: "Image") : name) } icon: { Image(systemName: path == nil ? "globe" : "photo") }.font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
            } else { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.ink.opacity(0.05)).frame(height: 180) }
        }
        .task {
            guard drawn == nil, let path, !path.lowercased().hasSuffix(".svg") else { return }
            let found = await app.client?.picture(path, of: of, most: 1_600)
            withAnimation(Moves.news) { (drawn, isMissing) = (found, found == nil) }
        }
    }
}

extension Client {
    /// - Parameter most: Pixels of its longer side.
    @concurrent func picture(_ path: String, of files: FilesOf, most: Int) async -> CGImage? {
        guard let data = try? await whole(path, of: files) else { return nil }
        return Pixels.read(data, most: most)
    }

    /// All of a file that belongs to another one, such as a picture on a page. Never one that often holds a secret, and none that is very large.
    @concurrent func whole(_ path: String, of files: FilesOf, most: Int = 25_000_000) async throws -> Data? {
        guard case .part(let about, var data) = try await file(path, of: files), !about.isHeld, about.size <= most else { return nil }
        while data.count < about.size {
            guard case .part(let more, let part) = try await file(path, of: files, start: data.count), more.tag == about.tag, !part.isEmpty else { return nil }
            data += part
        }
        return data
    }
}
