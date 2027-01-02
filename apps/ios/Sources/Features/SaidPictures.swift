import MisotoMotion
import MisotoTheme
import SwiftUI

/// The pictures of one message: one is shown as it is, several as a grid. What is not there to be shown has a quiet sign.
struct SaidPictures: View {
    var images: Passage.Images
    @Environment(\.talkKey) private var talk

    private static let gap: CGFloat = 8

    var body: some View {
        VStack(alignment: .trailing, spacing: Self.gap) {
            if images.shown.count == 1, let picture = images.shown.first {
                SaidPicture(talk: talk, picture: picture, size: picture.size(within: CGSize(width: SaidPicture.most, height: 320)))
            } else {
                let across = [2, 4].contains(images.shown.count) ? 2 : 3
                let side = (SaidPicture.most - Self.gap * CGFloat(across - 1)) / CGFloat(across)
                ForEach(Array(stride(from: 0, to: images.shown.count, by: across)), id: \.self) { first in
                    HStack(spacing: Self.gap) {
                        ForEach(images.shown[first..<min(first + across, images.shown.count)], id: \.id) { SaidPicture(talk: talk, picture: $0, size: CGSize(width: side, height: side)) }
                    }
                }
            }
            if images.hidden > 0 {
                Sign(images.hidden == 1 ? Text("Image") : Text("\(images.hidden) images"), "photo", .gray).font(.app(.footnote)).padding(.horizontal, 2)
            }
        }
    }
}

extension EnvironmentValues {
    /// The session that is read on this page.
    @Entry var talkKey: TalkKey?
}

extension SayingPicture {
    /// Never larger than it is, and one that is a mere strip still large enough to be seen and touched.
    func size(within most: CGSize) -> CGSize {
        let whole = CGSize(width: CGFloat(max(width, 1)), height: CGFloat(max(height, 1)))
        let scale = min(most.width / whole.width, most.height / whole.height, 1)
        return CGSize(width: max(whole.width * scale, 72), height: max(whole.height * scale, 44))
    }

    var name: Text { Text("Image, \(width) by \(height)") }
}

/// One of them, small. It is read when it comes in sight, and opens large.
private struct SaidPicture: View {
    /// Points across the largest.
    static let most: CGFloat = 280

    var talk: TalkKey?
    var picture: SayingPicture
    var size: CGSize
    @State private var drawn: CGImage?
    @State private var isMissing = false
    @State private var isInSight = false
    @State private var isOpen = false
    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var scale
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button { isOpen = true } label: {
            shape.fill(theme.ink.opacity(0.06))
                .overlay {
                    if let drawn { Image(drawn).resizable().scaledToFill().transition(.opacity) } else {
                        Image(systemName: isMissing ? "photo.badge.exclamationmark" : "photo").font(.app(.title3)).foregroundStyle(theme.colors.tertiaryInk)
                    }
                }
                .frame(width: size.width, height: size.height).clipShape(shape)
                .overlay { shape.strokeBorder(theme.hairline) }
                .contentShape(shape)
        }
        .buttonStyle(Pressable())
        .accessibilityLabel(picture.name).accessibilityHint(Text("Opens it large")).accessibilityAddTraits(.isImage)
        .inSight($isInSight)
        .task(id: isInSight) {
            guard isInSight, drawn == nil, let talk, let client = app.client else { return }
            let found = await PictureShelf.read(picture, of: talk, width: Int(Self.most * scale), client)
            guard !Task.isCancelled else { return }
            withAnimation(Moves.light) { (drawn, isMissing) = (found, found == nil) }
        }
        .fullScreenCover(isPresented: $isOpen) { LargePicture(talk: talk, picture: picture, small: drawn) }
    }
}

/// One of them as large as there is room, over everything else.
private struct LargePicture: View {
    var talk: TalkKey?
    var picture: SayingPicture
    /// Until the large one is there.
    var small: CGImage?
    @State private var large: CGImage?
    @State private var isMissing = false
    @Environment(AppModel.self) private var app

    /// Pixels across, which is enough to read what is on a screen.
    private static let most = 2400

    var body: some View {
        PictureStage(picture: large ?? small, size: CGSize(width: CGFloat(picture.width), height: CGFloat(picture.height)), name: picture.name) {
            if large == nil {
                if isMissing { Sign(Text("The image did not come"), "exclamationmark.triangle", .red).font(.app(.footnote)) } else { Spinner(size: 22) }
            }
        }
        .task {
            guard let talk, let client = app.client else { return }
            large = await PictureShelf.read(picture, of: talk, width: min(picture.width, Self.most), client)
            isMissing = large == nil
        }
    }
}

/// Pictures that were read, until the system wants the room back. Another picture never has the same id.
private enum PictureShelf {
    private final class Kept: Sendable {
        let picture: CGImage
        init(_ picture: CGImage) { self.picture = picture }
    }

    private nonisolated(unsafe) static let kept: NSCache<NSString, Kept> = {
        let cache = NSCache<NSString, Kept>()
        cache.totalCostLimit = 200_000_000
        return cache
    }()

    /// - Parameter width: Pixels across that are enough.
    @concurrent static func read(_ picture: SayingPicture, of talk: TalkKey, width: Int, _ client: Client) async -> CGImage? {
        let width = min(width, picture.width), name = "\(talk.machine)/\(talk.id)/\(picture.id)/\(width)" as NSString
        if let found = kept.object(forKey: name) { return found.picture }
        // A machine that cannot make it smaller gives it as it is.
        let longer = max(width, width * picture.height / max(picture.width, 1))
        guard let data = try? await client.picture(.said(talk: talk, picture: picture.id, width: width)), let drawn = Pixels.read(data, most: longer) else { return nil }
        kept.setObject(Kept(drawn), forKey: name, cost: drawn.bytesPerRow * drawn.height)
        return drawn
    }
}
