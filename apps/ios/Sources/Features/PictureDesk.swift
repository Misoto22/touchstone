import MisotoFoundation
import MisotoMotion
import MisotoTheme
import SwiftUI
import UniformTypeIdentifiers

/// One picture of a work: some are asked for two or four at a time.
struct Shot: Identifiable, Hashable {
    var work: StudioWork
    var number = 0

    var id: String { "\(work.studio)/\(work.id)/\(number)" }
    /// How wide it is for its height.
    var ratio: CGFloat { work.ratio }

    static func == (one: Self, other: Self) -> Bool { one.id == other.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension StudioWork {
    var ratio: CGFloat { width > 0 && height > 0 ? min(max(CGFloat(width) / CGFloat(height), 0.4), 2.6) : 1 }
    var title: Text { words.isEmpty ? Text("Without words") : Text(verbatim: words) }

    /// Only the gallery says where each was made.
    func made(in studio: String) -> StudioWork {
        var it = self
        if it.studio.isEmpty { it.studio = studio }
        return it
    }
}

extension StudioPrice {
    /// What so many cost, before they are asked for. Nil: nothing.
    func words(for number: Int) -> Text? {
        switch way {
        case .free: nil
        case .plan: Text("from your subscription")
        case .paid: cost(of: number).map { Text($0, format: .currency(code: "USD").precision(.fractionLength(2...3))) } ?? Text("price unknown")
        }
    }

    /// As the computer counts it, which compares the two.
    func cost(of number: Int) -> Double? { way == .paid ? each.map { ($0 * Double(number) * 1_000_000).rounded() / 1_000_000 } : nil }
}

/// What is being written for the next picture, and what is done with those that are there.
@MainActor @Observable
final class PictureDesk {
    struct Maker: Identifiable, Hashable {
        var studio: Studio
        var model: StudioModel
        var id: String { "\(studio.id) \(model.id)" }

        static func == (one: Self, other: Self) -> Bool { one.id == other.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    /// Something that costs, until its owner has agreed.
    struct Order {
        var maker: Maker
        var number: Int
        var deed: Deed
        var isFromPrompt: Bool
    }

    let wording = Wording()
    var wanted: String?
    var shape: String?
    var number = 1
    /// That of the picture it is to be like.
    var seed: String?
    /// The one that is changed.
    var begin: Shot?
    let attachments = Attachments()
    /// The one that is open large, and those beside it.
    var viewing: Shot?
    var order: Order?
    var problem: String?
    var saves: PictureFile?
    var shares: SharedFile?
    /// Somebody wants to write now.
    var writes = false

    var edits: Bool { begin != nil || !attachments.items.isEmpty }

    /// Those that can do what is wanted now.
    func makers(_ studios: [Studio]) -> [Maker] {
        studios.filter { $0.problem.isEmpty && !$0.needsKey }.flatMap { studio in
            studio.models.filter { $0.problem.isEmpty && $0.use != .other && (edits ? $0.edits : $0.writes) }.map { Maker(studio: studio, model: $0) }
        }
    }

    /// The one that was chosen, or else one that costs nothing.
    func maker(_ studios: [Studio]) -> Maker? {
        let all = makers(studios)
        return all.first { $0.id == wanted } ?? all.first { $0.model.price.way == .free } ?? all.first
    }

    /// True: it is asked for, and the field can be empty again.
    func send(_ words: String, _ app: AppModel) async -> Bool {
        guard let maker = maker(app.studios.value ?? []) else { return false }
        let price = maker.model.price, number = maker.model.use == .video ? 1 : number
        let wish = PictureWish(
            model: maker.model.id, words: words, shape: shape.flatMap { maker.model.shapes.contains($0) ? $0 : nil }, number: number, seed: maker.model.seeds ? seed : nil,
            begin: begin.map { PictureStart(studio: $0.work.studio, work: $0.work.id, number: $0.number) }, file: begin == nil ? attachments.given.first ?? "" : "", agreed: price.way != .free, cost: price.cost(of: number))
        let deed = Deed.draw(studio: maker.studio.id, wish: wish)
        guard price.way == .free else {
            order = Order(maker: maker, number: number, deed: deed, isFromPrompt: true)
            return false
        }
        return await pass(deed, app, isFromPrompt: true)
    }

    /// Its owner agreed to what it costs. Until then the words stayed in the field.
    func make(_ order: Order, _ app: AppModel) async {
        guard await pass(order.deed, app, isFromPrompt: order.isFromPrompt), order.isFromPrompt else { return }
        _ = wording.takeOut()
        wording.wasTaken()
    }

    /// Once more, in another way.
    func again(_ work: StudioWork, _ app: AppModel) async {
        guard let studio = app.studios.value?.first(where: { $0.id == work.studio }) else { return problem = String(localized: "What made it is away.") }
        let model = studio.models.first { $0.id == work.of }, price = model?.price
        let deed = Deed.drawAgain(studio: work.studio, work: work.id, isSame: false, agreed: (price?.way ?? .free) != .free, cost: price?.cost(of: 1))
        if let model, model.price.way != .free { order = Order(maker: .init(studio: studio, model: model), number: 1, deed: deed, isFromPrompt: false) } else { _ = await pass(deed, app, isFromPrompt: false) }
    }

    @discardableResult
    func pass(_ deed: Deed, _ app: AppModel, isFromPrompt: Bool) async -> Bool {
        problem = await whyRefused { try await app.make(deed) }
        guard problem == nil else { return false }
        withAnimation(Moves.room) {
            viewing = nil
            if isFromPrompt { (seed, begin) = (nil, nil); attachments.clear() }
        }
        return true
    }

    /// Its words and its seed are there to be changed: most of the picture stays.
    func vary(_ shot: Shot) {
        withAnimation(Moves.room) {
            wording.put(shot.work.words)
            (wanted, seed, begin, viewing) = ("\(shot.work.studio) \(shot.work.of)", shot.work.seed.isEmpty ? nil : shot.work.seed, nil, nil)
            shape = Self.shape(of: shot.work)
        }
        writes = true
    }

    func edit(_ shot: Shot) {
        withAnimation(Moves.room) { (begin, seed, shape, viewing) = (shot, nil, nil, nil) }
        wording.put("")
        attachments.clear()
        writes = true
    }

    private static func shape(of work: StudioWork) -> String? {
        let all: [(String, CGFloat)] = [("1:1", 1), ("3:2", 1.5), ("2:3", 2 / 3), ("16:9", 16 / 9), ("9:16", 9 / 16)]
        return all.min { abs(log($0.1 / work.ratio)) < abs(log($1.1 / work.ratio)) }?.0
    }

    // What is done with the file itself.

    private func whole(_ shot: Shot, _ app: AppModel) async -> Data? {
        let data = try? await app.client?.picture(.made(studio: shot.work.studio, work: shot.work.id, number: shot.number, isSmall: false))
        if data == nil { problem = String(localized: "The image did not come") }
        return data
    }

    func copy(_ shot: Shot, _ app: AppModel) async { if let data = await whole(shot, app) { Clipboard.put(picture: data) } }
    func save(_ shot: Shot, _ app: AppModel) async { if let data = await whole(shot, app) { saves = PictureFile(data: data, name: Self.name(of: shot, data)) } }

    func share(_ shot: Shot, _ app: AppModel) async {
        guard let data = await whole(shot, app) else { return }
        let place = FileManager.default.temporaryDirectory.appending(path: Self.name(of: shot, data))
        if (try? data.write(to: place)) != nil { shares = SharedFile(url: place) }
    }

    func useInSession(_ shot: Shot, _ app: AppModel) async {
        guard let data = await whole(shot, app) else { return }
        viewing = nil
        app.along = data
        (app.tab, app.paths[.sessions], app.beginsSession) = (.sessions, [], true)
    }

    private static func name(of shot: Shot, _ data: Data) -> String {
        let words = shot.work.words.split { !$0.isLetter && !$0.isNumber }.prefix(6).joined(separator: " ")
        return "\(words.isEmpty ? shot.work.model : words).\(PictureFile.type(of: data).preferredFilenameExtension ?? "png")"
    }
}

/// A picture on its way into a folder.
struct PictureFile: FileDocument {
    static var readableContentTypes: [UTType] { [.png, .jpeg, .webP, .mpeg4Movie] }
    var data: Data
    var name: String

    init(data: Data, name: String) { (self.data, self.name) = (data, name) }
    init(configuration: ReadConfiguration) throws { (data, name) = (configuration.file.regularFileContents ?? Data(), configuration.file.filename ?? "") }
    func fileWrapper(configuration _: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }

    /// By how it begins.
    static func type(of data: Data) -> UTType {
        let start = [UInt8](data.prefix(12))
        if start.starts(with: [0xFF, 0xD8]) { return .jpeg }
        if start.starts(with: Array("RIFF".utf8)) { return .webP }
        if start.dropFirst(4).starts(with: Array("ftyp".utf8)) { return .mpeg4Movie }
        return .png
    }
}

/// What the desk asks and hands out, over the page or over the large picture: whichever is in front.
struct PictureHands: ViewModifier {
    @Bindable var desk: PictureDesk
    var isInFront: Bool
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content
            .fileExporter(isPresented: shown(\.saves), document: desk.saves, contentType: desk.saves.map { PictureFile.type(of: $0.data) } ?? .png, defaultFilename: desk.saves?.name) { _ in }
            .shares(Binding { isInFront ? desk.shares : nil } set: { desk.shares = $0 })
            .confirms(question, isPresented: shown(\.order), note: note) {
                if let order = desk.order { Button("Make it") { Task { await desk.make(order, app) } } }
            }
            .refusal(Binding { isInFront ? desk.problem : nil } set: { desk.problem = $0 })
    }

    private func shown<Value>(_ path: ReferenceWritableKeyPath<PictureDesk, Value?>) -> Binding<Bool> {
        Binding { isInFront && desk[keyPath: path] != nil } set: { if !$0 { desk[keyPath: path] = nil } }
    }

    private var question: Text {
        guard let order = desk.order else { return Text(verbatim: "") }
        let name = order.maker.model.name
        if order.maker.model.price.way == .plan { return Text("Make it with your \(order.maker.studio.name) subscription?") }
        guard let words = order.maker.model.price.words(for: order.number), order.maker.model.price.each != nil else { return Text("Make it with \(name)? Nobody says what it costs.") }
        return Text("Make it with \(name) for \(words)?")
    }

    private var note: Text? {
        guard let order = desk.order else { return nil }
        return order.maker.model.price.way == .plan ? Text("It takes a part of what is left there.") : Text("\(order.maker.studio.name) charges it to your account there.")
    }
}
