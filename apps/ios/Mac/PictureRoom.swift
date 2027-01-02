import MisotoMotion
import MisotoTheme
import SwiftUI

extension View {
    /// Where a picture grows from when it is opened.
    func zoomSource(_ id: String, in space: Namespace.ID) -> some View { matchedGeometryEffect(id: id, in: space) }

    /// Shows the chosen picture over the page.
    func opensLarge(_ desk: PictureDesk, in space: Namespace.ID) -> some View { modifier(OpensLarge(desk: desk, space: space)) }
}

private struct OpensLarge: ViewModifier {
    var desk: PictureDesk
    var space: Namespace.ID

    func body(content: Content) -> some View {
        content.accessibilityHidden(desk.viewing != nil)
            .overlay { if let shot = desk.viewing { PictureRoom(first: shot, desk: desk, space: space).transition(.opacity) } }
    }
}

/// One picture over the page, grown from its place in the grid. The arrows lead to those beside it.
private struct PictureRoom: View {
    var first: Shot
    @Bindable var desk: PictureDesk
    var space: Namespace.ID
    @State private var isLarge = false
    @State private var isForward = true
    /// Those that can be reached, as they were when it was opened.
    @State private var all: [Shot] = []
    @State private var looksNear = false
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @ReduceMotion private var reduceMotion

    @AppStorage("pictures.words") private var wide = 248.0

    private static let stage = "stage"

    var body: some View {
        let shot = desk.viewing ?? first, place = all.firstIndex(of: shot)
        HStack(spacing: 0) {
            // Where it will stand, and the picture on its way there.
            Color.clear.aspectRatio(shot.ratio, contentMode: .fit).matchedGeometryEffect(id: Self.stage, in: space).overlay {
                LargeFace(shot: shot).clipShape(.rect(cornerRadius: isLarge ? 10 : 6, style: .continuous))
                    .matchedGeometryEffect(id: isLarge || reduceMotion ? Self.stage : shot.id, in: space, isSource: false)
                    .onTapGesture { if shot.work.use == .image { looksNear = true } }
                    .id(shot.id).transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(x: isForward ? 60 : -60).combined(with: .opacity), removal: .opacity))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).padding(28)
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 2) {
                    Button("Previous", systemImage: "chevron.left") { go(-1) }.keyboardShortcut(.leftArrow, modifiers: []).disabled((place ?? 0) == 0)
                    Button("Next", systemImage: "chevron.right") { go(1) }.keyboardShortcut(.rightArrow, modifiers: []).disabled(place.map { $0 + 1 >= all.count } ?? true)
                    Spacer()
                    Button("Close", systemImage: "xmark", action: close).keyboardShortcut(.cancelAction)
                }
                .buttonStyle(BarSign(size: 13)).padding(.horizontal, -6)
                ScrollView { PictureWords(shot: shot).frame(maxWidth: .infinity, alignment: .leading) }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
                PictureDeeds(shot: shot, desk: desk)
            }
            .frame(width: wide).gripped(at: .leading, width: $wide, in: 220...460, usual: 248).padding(.trailing, 28).padding(.vertical, 24).opacity(isLarge ? 1 : 0)
        }
        .background { Ground.paper.opacity(isLarge ? 1 : 0).contentShape(.rect) }
        .onAppear {
            all = app.shots
            withAnimation(Moves.room) { isLarge = true }
        }
        .sheet(isPresented: $looksNear) { Near(shot: shot) }
    }

    private func go(_ step: Int) {
        guard let shot = desk.viewing, let place = all.firstIndex(of: shot), all.indices.contains(place + step) else { return }
        isForward = step > 0
        withAnimation(Moves.choice) { desk.viewing = all[place + step] }
    }

    private func close() { withAnimation(Moves.room) { isLarge = false } completion: { desk.viewing = nil } }
}

/// As large as it is, by itself.
private struct Near: View {
    var shot: Shot
    @State private var whole: CGImage?
    @Environment(AppModel.self) private var app

    var body: some View {
        PictureStage(picture: whole ?? PictureStore.kept(shot), size: CGSize(width: shot.work.width, height: shot.work.height), name: shot.work.title) { if whole == nil { Spinner(size: 22) } }
            .task { if let data = try? await app.client?.picture(.made(studio: shot.work.studio, work: shot.work.id, number: shot.number, isSmall: false)) { whole = await PictureStore.decoded(data, most: 4096) } }
    }
}
