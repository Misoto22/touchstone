import MisotoMotion
import MisotoTheme
import SwiftUI

extension View {
    /// Where a picture grows from when it is opened.
    func zoomSource(_ id: String, in space: Namespace.ID) -> some View { matchedTransitionSource(id: id, in: space) }

    /// Shows the chosen picture over everything else.
    func opensLarge(_ desk: PictureDesk, in space: Namespace.ID) -> some View {
        fullScreenCover(isPresented: Binding { desk.viewing != nil } set: { if !$0 { desk.viewing = nil } }) {
            if let shot = desk.viewing { PictureRoom(first: shot, desk: desk, space: space).modifier(PictureHands(desk: desk, isInFront: true)) }
        }
    }
}

/// One picture on the whole screen, with its words below it. A swipe leads to the next one, and one down puts it back into its place.
private struct PictureRoom: View {
    var desk: PictureDesk
    var space: Namespace.ID
    @State private var all: [Shot] = []
    @State private var at: String?
    @State private var looksNear = false
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    private let first: Shot

    init(first: Shot, desk: PictureDesk, space: Namespace.ID) {
        (self.first, self.desk, self.space) = (first, desk, space)
        _at = State(initialValue: first.id)
        _all = State(initialValue: [first])
    }

    var body: some View {
        let shot = all.first { $0.id == at } ?? first
        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(all) { each in
                        LargeFace(shot: each).aspectRatio(each.ratio, contentMode: .fit).clipShape(.rect(cornerRadius: 12, style: .continuous))
                            .onTapGesture { if each.work.use == .image { looksNear = true } }
                            .padding(.horizontal, Space.margin).containerRelativeFrame([.horizontal, .vertical])
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging).scrollPosition(id: $at).scrollIndicators(.hidden).frame(maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 16) {
                ScrollView { PictureWords(shot: shot).frame(maxWidth: .infinity, alignment: .leading) }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: 220).fixedSize(horizontal: false, vertical: true)
                PictureDeeds(shot: shot, desk: desk)
            }
            .padding(Space.margin)
        }
        .padding(.top, 52)
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark") { desk.viewing = nil }
                .labelStyle(.iconOnly).font(.system(size: 17, weight: .semibold)).foregroundStyle(theme.ink).frame(width: 44, height: 44).contentShape(.circle)
                .glassEffect(.regular.interactive(), in: .circle).buttonStyle(.plain).padding(.trailing, 16)
        }
        .background(Ground.paper).misotoTheme(.touchstone)
        .navigationTransition(.zoom(sourceID: shot.id, in: space))
        .onAppear {
            // The others come once it stands, so that it does not jump on its way.
            let shots = app.shots
            if shots.contains(first) { all = shots }
        }
        .onChange(of: at) { if let shot = all.first(where: { $0.id == at }) { desk.viewing = shot } }
        .fullScreenCover(isPresented: $looksNear) { Near(shot: shot) }
    }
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
