import AVKit
import MisotoMotion
import MisotoTheme
import SwiftUI

/// A picture as large as it is given room: the small one at once, and the large one as soon as it is here. A film plays.
struct LargeFace: View {
    var shot: Shot
    @State private var large: CGImage?
    @State private var player: AVPlayer?
    @State private var isMissing = false
    @Environment(AppModel.self) private var app

    /// Pixels of the longer side, which fill every screen.
    private static let most = 2600

    var body: some View {
        // What fills it is laid over it, and so cannot make it larger.
        Color.clear.overlay { PictureFace(shot: shot) }.overlay {
            if let large { Image(large).resizable().interpolation(.high).scaledToFill().transition(.opacity) }
        }
        .overlay { if let player { VideoPlayer(player: player) } }
        .clipped()
        .overlay(alignment: .bottom) { if isMissing { Sign(Text("The image did not come"), "exclamationmark.triangle", .red).font(.app(.footnote)).padding(8).background(.regularMaterial, in: .capsule).padding(12) } }
        .accessibilityElement(children: .ignore).accessibilityLabel(shot.work.title).accessibilityAddTraits(.isImage)
        .task(id: shot.id) {
            (large, player, isMissing) = (nil, nil, false)
            // Those that are only passed on the way to another are not fetched.
            guard let client = app.client, (try? await Task.sleep(for: .milliseconds(180))) != nil else { return }
            let data = try? await client.picture(.made(studio: shot.work.studio, work: shot.work.id, number: shot.number, isSmall: false))
            guard !Task.isCancelled else { return }
            guard let data else { return isMissing = true }
            if shot.work.use == .video {
                let place = FileManager.default.temporaryDirectory.appending(path: "film-\(abs(shot.id.hashValue)).mp4")
                if (try? data.write(to: place)) != nil { player = AVPlayer(url: place); player?.play() }
                return
            }
            let drawn = await PictureStore.decoded(data, most: Self.most)
            guard !Task.isCancelled else { return }
            withAnimation(Moves.light) { (large, isMissing) = (drawn, drawn == nil) }
        }
        .onDisappear { player?.pause() }
    }
}

/// What was asked for, with what, and when.
struct PictureWords: View {
    var shot: Shot
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let work = shot.work
        VStack(alignment: .leading, spacing: 16) {
            work.title.font(.app(.callout)).foregroundStyle(theme.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 7) {
                line("Model", work.model)
                line("Made by", app.studios.value?.first { $0.id == work.studio }?.name ?? "")
                line("Size", work.width > 0 ? "\(work.width) × \(work.height)" : "")
                line("Seed", work.seed)
                line("Project", work.project)
                line("When", work.finished.map { moment($0, at: .now) } ?? "")
                line("Took", took)
                line("Cost", work.cost.map { $0.formatted(.currency(code: "USD").precision(.fractionLength(2...3))) } ?? "")
            }
            .font(.app(.footnote))
        }
    }

    private var took: String {
        guard let at = shot.work.at, let finished = shot.work.finished, finished > at else { return "" }
        return length(finished.timeIntervalSince(at))
    }

    @ViewBuilder
    private func line(_ name: LocalizedStringResource, _ value: String) -> some View {
        if !value.isEmpty {
            GridRow {
                Text(name).foregroundStyle(theme.secondaryInk)
                Text(verbatim: value).foregroundStyle(theme.ink).monospacedDigit().textSelection(.enabled).lineLimit(2)
            }
        }
    }
}

/// What one mostly does with it, and the rest behind a button.
struct PictureDeeds: View {
    var shot: Shot
    var desk: PictureDesk
    @Environment(AppModel.self) private var app

    var body: some View {
        FlowLine(spacing: 8) {
            if shot.work.repeats { Button("Again", systemImage: "arrow.clockwise") { Task { await desk.again(shot.work, app) } } }
            Button("Vary", systemImage: "slider.horizontal.below.square.and.square.filled") { desk.vary(shot) }
            if shot.work.use == .image { Button("Edit", systemImage: "paintbrush") { desk.edit(shot) } }
            Button("Save", systemImage: "square.and.arrow.down") { Task { await desk.save(shot, app) } }
            Menu { PictureActions(shot: shot, desk: desk) } label: { Image(systemName: "ellipsis").frame(width: 32, height: Ground.button).contentShape(.rect) }.accessibilityLabel(Text("More"))
        }
        .buttonStyle(.quiet).buttonBorderShape(.capsule).font(.app(.footnote, .medium))
    }
}

extension AppModel {
    /// Every picture one after another, as they lie in the gallery.
    var shots: [Shot] { (gallery.value ?? []).flatMap { work in (0..<max(work.files, 0)).map { Shot(work: work, number: $0) } } }
}
