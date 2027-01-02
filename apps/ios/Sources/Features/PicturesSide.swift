import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Pictures: what the next one is to be, what is made now, what waits, and all that were made.
struct PicturesSide: View {
    var desk: PictureDesk
    var space: Namespace.ID
    @State private var setsUp = false
    @Environment(AppModel.self) private var app

    var body: some View {
        LoadedContent(loaded: app.studios) { studios, at in
            let works = studios.flatMap { studio in studio.works.map { $0.made(in: studio.id) } }
            let running = works.filter { $0.state == .running }, waiting = works.filter { $0.state == .waiting }
            let failed = works.filter { $0.state == .failed && at.timeIntervalSince($0.finished ?? at) < 86_400 }
            VStack(alignment: .leading, spacing: 10) {
                if desk.maker(studios) != nil || desk.edits { PicturePrompt(desk: desk, studios: studios)
                    StudioSigns(studios: studios) { setsUp = true }
                } else { nothing(studios) }
            }
            if !running.isEmpty || !waiting.isEmpty || !failed.isEmpty {
                VStack(alignment: .leading, spacing: 20) {
                    // One has the room for its words beside it. Several stand next to each other.
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 16) { ForEach(running) { Developing(work: $0, isAlone: running.count == 1).transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading))) } }
                            .containerRelativeFrame(running.count == 1 ? .horizontal : [], alignment: .leading)
                    }
                    .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    Waiting(works: waiting)
                    Waiting(works: failed)
                }
                .animation(Moves.news, value: running.map(\.id) + waiting.map(\.id) + failed.map(\.id))
            }
            LoadedContent(loaded: app.gallery) { all, _ in
                if all.isEmpty, desk.maker(studios) != nil { EmptyScene("Nothing was made yet", systemImage: "photo.on.rectangle.angled", description: Text("Write what you want to see. It develops here.")) }
                Gallery(works: all, at: app.gallery.at, desk: desk, space: space)
            }
        }
        .sheet(isPresented: $setsUp) { NavigationStack { SheetPage(Text("Providers"), leaves: .close) { ProvidersSettings(chosen: "fal") } }.asSheet() }
    }

    /// Nobody can make one now: why, and what to do.
    private func nothing(_ studios: [Studio]) -> some View {
        EmptyScene {
            Label { studios.isEmpty ? Text("Nothing makes pictures yet") : Text("ComfyUI is asleep") } icon: { Image(systemName: studios.isEmpty ? "paintbrush" : "moon.zzz") }
        } words: {
            studios.isEmpty ? Text("Start ComfyUI on one of your machines, or set up a provider.") : Text("Start it on \(studios.map(\.name).formatted(.list(type: .or))). This page goes on by itself.")
        } actions: {
            Button("Set up a provider", systemImage: "slider.horizontal.3") { setsUp = true }.buttonStyle(.quiet)
        }
    }
}

/// How the makers are: how full the graphics card is, and who is away.
private struct StudioSigns: View {
    var studios: [Studio]
    var setUp: () -> Void
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        FlowLine(spacing: 16) {
            ForEach(studios) { studio in
                if !studio.problem.isEmpty { Sign(Text("\(studio.name): \(studio.problem)"), "moon.zzz", .amber).help(studio.problem) } else if let memory = studio.memory, memory.total > 0 {
                    HStack(spacing: 6) {
                        UsageRing(share: 1 - memory.free / memory.total, size: 13)
                        Text("\(studio.name), \(size(memory.total - memory.free)) of \(size(memory.total))").monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Button("Providers", systemImage: "slider.horizontal.3", action: setUp).buttonStyle(.plain)
        }
        .font(.app(.footnote)).foregroundStyle(theme.secondaryInk).lineLimit(1).frame(minHeight: 24).padding(.leading, Ground.isTable ? 10 : 0)
    }
}

// MARK: the next one

private struct PicturePrompt: View {
    @Bindable var desk: PictureDesk
    var studios: [Studio]
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let maker = desk.maker(studios)
        VStack(alignment: .leading, spacing: 8) {
            if let begin = desk.begin {
                HStack(spacing: 10) {
                    PictureFace(shot: begin).frame(width: 56 * min(begin.ratio, 1.5), height: 56).clipShape(.rect(cornerRadius: 10, style: .continuous))
                    Text("This one is changed").font(.app(.footnote, .medium)).foregroundStyle(theme.secondaryInk)
                    Button("Not this one", systemImage: "xmark") { withAnimation(Moves.room) { desk.begin = nil } }.labelStyle(.iconOnly).font(.app(.caption, .semibold)).foregroundStyle(theme.secondaryInk).frame(width: 32, height: 32).contentShape(.rect).buttonStyle(.plain)
                }
                .transition(.opacity.combined(with: .offset(y: 8)))
            }
            Composer(wording: desk.wording, attachments: desk.begin == nil ? desk.attachments : nil, prompt: desk.edits ? "What is to change?" : "What do you want to see?", begins: $desk.writes, send: { words, _ in await desk.send(words, app) }) {
                makers(maker)
                if let maker {
                    if !maker.model.shapes.isEmpty { shapes(maker.model.shapes) }
                    if maker.model.use == .image { numbers }
                    if desk.seed != nil, maker.model.seeds {
                        Button { withAnimation(Moves.choice) { desk.seed = nil } } label: { ChipFace(words: Text("Same seed")) { Image(systemName: "xmark") } }.buttonStyle(.plain).transition(.scale.combined(with: .opacity))
                    }
                    if let price = maker.model.price.words(for: maker.model.use == .image ? desk.number : 1) { price.font(.app(.footnote).monospacedDigit()).foregroundStyle(theme.secondaryInk).contentTransition(.numericText()).padding(.leading, 4).fixedSize() }
                }
            }
            .padding(.horizontal, -Space.field).padding(.bottom, -8).environment(\.isOnPage, true)
            if maker == nil { Sign(Text("None of the models here can change a picture"), "exclamationmark.triangle", .amber).font(.app(.footnote)) }
        }
    }

    private func makers(_ maker: PictureDesk.Maker?) -> some View {
        Chip(title: "Model", words: Text(verbatim: maker?.model.name ?? "")) { if let maker { PictureMaker(model: maker.model, size: 15) } } options: {
            let all = desk.makers(studios)
            ForEach(studios.filter { studio in all.contains { $0.studio.id == studio.id } }) { studio in
                Picker(selection: Binding { maker?.id ?? "" } set: { desk.wanted = $0 }) {
                    ForEach(all.filter { $0.studio.id == studio.id }) { one in
                        Label { Text(verbatim: one.model.name) } icon: { PictureMaker(model: one.model, size: 16) }.tag(one.id)
                    }
                } label: { Text(verbatim: studio.name) }
                .pickerStyle(.inline)
            }
        }
    }

    private func shapes(_ all: [String]) -> some View {
        let now = desk.shape.flatMap { all.contains($0) ? $0 : nil }
        return Chip(title: "Shape", words: now.map { Text(verbatim: $0) }) { Image(systemName: Self.symbol(now)) } options: {
            Picker("Shape", selection: $desk.shape) {
                Label("As it likes", systemImage: "aspectratio").tag(String?.none)
                ForEach(all, id: \.self) { Label($0, systemImage: Self.symbol($0)).tag(Optional($0)) }
            }
        }
    }

    private static func symbol(_ shape: String?) -> String {
        switch shape {
        case "1:1": "square"
        case "3:2", "16:9", "4:3": "rectangle"
        case "2:3", "9:16", "3:4": "rectangle.portrait"
        default: "aspectratio"
        }
    }

    private var numbers: some View {
        Chip(title: "How many", words: Text(verbatim: "×\(desk.number)")) { EmptyView() } options: {
            Picker("How many", selection: $desk.number) { ForEach(1...4, id: \.self) { Text($0, format: .number).tag($0) } }
        }
    }
}

// MARK: what is made now

/// A picture that comes out of the noise, in its own shape, with a ring for how far it is.
private struct Developing: View {
    var work: StudioWork
    var isAlone: Bool
    @State private var look: CGImage?
    @State private var room: CGFloat = 600
    @Environment(AppModel.self) private var app
    @Environment(PictureDesk.self) private var desk
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let isNarrow = room < 560 || !isAlone, height = isAlone ? min(isNarrow ? 340 : 260, room / work.ratio) : 200
        let layout = isNarrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 20))
        layout {
            tile.frame(width: height * work.ratio, height: height).clipShape(.rect(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                work.title.font(.app(.callout, .medium)).foregroundStyle(theme.ink).lineLimit(isNarrow ? 2 : 5)
                WorkFacts(work: work)
                if let at = work.at { TimelineView(.periodic(from: .now, by: 1)) { Text(verbatim: length(max(0, $0.date.timeIntervalSince(at)))).monospacedDigit() }.font(.app(.footnote)).foregroundStyle(theme.secondaryInk) }
                Act("Stop", symbol: "stop.fill") { try await app.make(.stopDrawing(studio: work.studio, work: work.id)) }.buttonStyle(.quiet).buttonBorderShape(.capsule).font(.app(.footnote, .medium)).padding(.top, 4)
            }
            .frame(maxWidth: isAlone ? .infinity : height * work.ratio, alignment: .leading)
        }
        .frame(maxWidth: isAlone ? .infinity : nil, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if isAlone { room = $0 } }
        .task(id: work.look) {
            guard work.look > 0, let data = try? await app.client?.picture(.look(studio: work.studio, work: work.id)), let drawn = await PictureStore.decoded(data, most: 900), !Task.isCancelled else { return }
            withAnimation(Moves.light) { look = drawn }
        }
    }

    private var tile: some View {
        ZStack {
            if let look { Image(look).resizable().interpolation(.high).scaledToFill().blur(radius: 10 * (1 - (work.progress ?? 0.5)), opaque: true).id(ObjectIdentifier(look)).transition(.opacity) } else { Noise() }
        }
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 6) {
                if let progress = work.progress {
                    UsageRing(share: progress, size: 16, hue: .blue)
                    Text(progress, format: .percent.precision(.fractionLength(0))).font(.app(.caption, .semibold).monospacedDigit()).contentTransition(.numericText(value: progress))
                } else { Spinner(size: 16) }
            }
            .foregroundStyle(theme.ink).padding(.horizontal, 9).frame(height: 28).background(.regularMaterial, in: .capsule).padding(10)
            .animation(Moves.news, value: work.progress)
        }
        .accessibilityElement(children: .combine).accessibilityLabel(Text("Drawing"))
    }
}

/// Colours that find their place, before there is anything to see.
struct Noise: View {
    @State private var isInSight = true
    @ReduceMotion private var reduceMotion
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !isInSight || reduceMotion)) { now in
            let turn = now.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600) * 0.7
            MeshGradient(
                width: 3, height: 3,
                points: [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [Float(0.5 + 0.22 * cos(turn)), Float(0.5 + 0.22 * sin(turn * 1.3))], [1, 0.5], [0, 1], [0.5, 1], [1, 1]],
                colors: [.blue.opacity(0.10), .blue.opacity(0.14), .orange.opacity(0.10), .blue.opacity(0.10), .blue.opacity(0.34), .orange.opacity(0.18), .orange.opacity(0.10), .teal.opacity(0.14), .blue.opacity(0.10)])
        }
        .background(theme.ink.opacity(0.05)).inSight($isInSight)
    }
}

/// With what, and for whom.
struct WorkFacts: View {
    var work: StudioWork
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 5) {
            if !work.project.isEmpty { TalkTile(name: work.project, size: 16) }
            Text(verbatim: [work.project, work.model, app.studios.value?.first { $0.id == work.studio }?.name ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).oneLine()
        }
        .font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
    }
}

/// What waits, in its order, or what did not come.
private struct Waiting: View {
    var works: [StudioWork]
    @State private var problem: String?
    @Environment(AppModel.self) private var app
    @Environment(PictureDesk.self) private var desk
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        if !works.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(works.enumerated()), id: \.element.id) { place, work in
                    if place > 0 { Between(inset: Space.words) }
                    let isFailed = work.state == .failed
                    Row(title: work.title, endsInControl: true) { frame(work, place) } detail: {
                        if isFailed { Sign(Text(verbatim: work.problem.isEmpty ? String(localized: "Failed") : work.problem), "exclamationmark.triangle", .red) } else { WorkFacts(work: work) }
                    } end: {
                        HStack(spacing: 4) {
                            if isFailed, work.repeats { Act("Try again", symbol: "arrow.clockwise") { await desk.again(work, app) } }
                            if !isFailed {
                                // Others decide themselves what comes first.
                                if place > 0, !work.studio.hasPrefix("@") { Act("Make it next", symbol: "arrow.up.to.line") { try await app.make(.drawFirst(studio: work.studio, work: work.id)) } }
                                Act("Stop", symbol: "xmark") { try await app.make(.stopDrawing(studio: work.studio, work: work.id)) }
                            }
                        }
                        .labelStyle(.iconOnly).buttonStyle(.quiet).buttonBorderShape(.circle).controlSize(.small)
                    } under: {}
                    .transition(.opacity)
                }
            }
            .rows()
        }
    }

    /// The shape that it will have, with its place in the line.
    private func frame(_ work: StudioWork, _ place: Int) -> some View {
        let side = Space.icon * 0.86, isWide = work.ratio > 1
        return RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(theme.secondaryInk.opacity(0.45), style: .init(lineWidth: 1, dash: work.state == .failed ? [] : [3, 2.5]))
            .frame(width: isWide ? side : side * work.ratio, height: isWide ? side / work.ratio : side)
            .overlay {
                if work.state == .failed { Image(systemName: "xmark").font(.app(.caption, .semibold)).foregroundStyle(Hue.red.words) } else {
                    Text(place + 1, format: .number).font(.app(.caption, .semibold).monospacedDigit()).foregroundStyle(theme.secondaryInk).contentTransition(.numericText())
                }
            }
            .frame(width: Space.icon)
    }
}
