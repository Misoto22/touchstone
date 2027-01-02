import MisotoMotion
import MisotoTheme
import SwiftUI

/// Everything that was made, by day, in rows that are filled to the edge: each picture keeps its proportions.
struct Gallery: View {
    var works: [StudioWork]
    /// When they were told, which is another time with each change.
    var at: Date
    var desk: PictureDesk
    var space: Namespace.ID
    @State private var width: CGFloat = 0
    @State private var days: [PictureDay] = []
    @Environment(\.misotoTheme) private var theme

    private struct Cue: Equatable {
        var at: Date
        var width: CGFloat
    }

    var body: some View {
        // Lazy all the way down: only the rows in sight are there.
        LazyVStack(alignment: .leading, spacing: PictureDay.gap) {
            ForEach(days) { day in
                Text(verbatim: day.name).font(.app(.footnote, .medium)).foregroundStyle(theme.secondaryInk).accessibilityAddTraits(.isHeader)
                    .padding(.top, day.id == days.first?.id ? 0 : 20).padding(.bottom, 6)
                ForEach(day.rows) { row in
                    HStack(spacing: PictureDay.gap) { ForEach(row.shots) { PictureTile(shot: $0, desk: desk, space: space).frame(width: row.height * $0.ratio, height: row.height) } }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded(.down) } action: { width = $0 }
        .onChange(of: Cue(at: at, width: width), initial: true) { if width > 0 { days = PictureDay.laidOut(works, width: width) } }
    }
}

struct PictureDay: Identifiable {
    struct Row: Identifiable {
        var shots: [Shot]
        var height: CGFloat
        var id: String { shots[0].id }
    }

    /// Today and yesterday by name.
    var name: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return String(localized: "Today") }
        if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
        let isThisYear = calendar.isDate(date, equalTo: .now, toGranularity: .year)
        return date.formatted(isThisYear ? .dateTime.weekday(.wide).day().month(.wide) : .dateTime.day().month(.wide).year())
    }

    static let gap: CGFloat = 4
    var date: Date
    var rows: [Row]
    var id: Date { date }

    static func laidOut(_ works: [StudioWork], width: CGFloat) -> [PictureDay] {
        let calendar = Calendar.current, tall: CGFloat = width < 500 ? 130 : 180
        var days: [(Date, [Shot])] = []
        for work in works where work.files > 0 {
            let day = calendar.startOfDay(for: work.finished ?? work.at ?? .distantPast), shots = (0..<work.files).map { Shot(work: work, number: $0) }
            if days.last?.0 == day { days[days.count - 1].1 += shots } else { days.append((day, shots)) }
        }
        return days.map { day, shots in
            var rows: [Row] = [], row: [Shot] = [], sum: CGFloat = 0
            for shot in shots {
                row.append(shot)
                sum += shot.ratio
                let height = (width - gap * CGFloat(row.count - 1)) / sum
                if height <= tall * 1.15 { (rows, row, sum) = (rows + [Row(shots: row, height: height)], [], 0) }
            }
            // The last ones are as tall as the others, and leave the rest of the line free.
            if !row.isEmpty { rows.append(Row(shots: row, height: min(tall, (width - gap * CGFloat(row.count - 1)) / sum))) }
            return PictureDay(date: day, rows: rows)
        }
    }
}

/// One of them in the grid.
private struct PictureTile: View {
    var shot: Shot
    var desk: PictureDesk
    var space: Namespace.ID

    var body: some View {
        Button { withAnimation(Moves.news) { desk.viewing = shot } } label: {
            PictureFace(shot: shot).clipShape(.rect(cornerRadius: 6, style: .continuous)).contentShape(.rect)
        }
        .buttonStyle(Pressable()).zoomSource(shot.id, in: space)
        .accessibilityLabel(shot.work.title).accessibilityHint(Text("Opens it large"))
        .menuAtPointer { PictureActions(shot: shot, desk: desk) }
    }
}

/// The small version, filling what it is given. It is read when it is laid out, and let go when it is scrolled away before it came.
struct PictureFace: View {
    var shot: Shot
    @State private var drawn: CGImage?
    @State private var isMissing = false
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    init(shot: Shot) {
        self.shot = shot
        _drawn = State(initialValue: PictureStore.kept(shot))
    }

    var body: some View {
        Color.clear
            .overlay {
                if let drawn { Image(drawn).resizable().interpolation(.medium).scaledToFill().transition(.opacity) } else {
                    theme.ink.opacity(0.05).overlay { if isMissing { Image(systemName: shot.work.use == .video ? "film" : "photo").font(.app(.title3)).foregroundStyle(theme.colors.tertiaryInk) } }
                }
            }
            .overlay(alignment: .bottomLeading) { if shot.work.use == .video, drawn != nil { Image(systemName: "play.fill").font(.app(.caption)).foregroundStyle(.white).shadow(radius: 3).padding(8) } }
            .clipped()
            .task(id: shot.id) {
                if let kept = PictureStore.kept(shot) { return drawn = kept }
                guard let client = app.client else { return }
                let found = await PictureStore.small(shot, client)
                guard !Task.isCancelled else { return }
                withAnimation(Moves.light) { (drawn, isMissing) = (found, found == nil) }
            }
    }
}

/// Small pictures that were read, until the system wants the room back. What was made never changes.
enum PictureStore {
    private final class Kept: Sendable {
        let picture: CGImage
        init(_ picture: CGImage) { self.picture = picture }
    }

    private nonisolated(unsafe) static let all: NSCache<NSString, Kept> = {
        let cache = NSCache<NSString, Kept>()
        cache.totalCostLimit = 160_000_000
        return cache
    }()

    static func kept(_ shot: Shot) -> CGImage? { all.object(forKey: shot.id as NSString)?.picture }

    @concurrent static func small(_ shot: Shot, _ client: Client) async -> CGImage? {
        guard let data = try? await client.picture(.made(studio: shot.work.studio, work: shot.work.id, number: shot.number, isSmall: true)), !Task.isCancelled, let drawn = Pixels.read(data, most: 512) else { return nil }
        all.setObject(Kept(drawn), forKey: shot.id as NSString, cost: drawn.bytesPerRow * drawn.height)
        return drawn
    }

    @concurrent static func decoded(_ data: Data, most: Int) async -> CGImage? { Pixels.read(data, most: most) }
}

/// What can be done with a picture, as the lines of a menu.
struct PictureActions: View {
    var shot: Shot
    var desk: PictureDesk
    @Environment(AppModel.self) private var app

    var body: some View {
        Section {
            if shot.work.repeats { Button("Again", systemImage: "arrow.clockwise") { Task { await desk.again(shot.work, app) } } }
            Button("Vary", systemImage: "slider.horizontal.below.square.and.square.filled") { desk.vary(shot) }
            if shot.work.use == .image { Button("Edit", systemImage: "paintbrush") { desk.edit(shot) } }
        }
        Section {
            if shot.work.use == .image { Button("Copy", systemImage: "doc.on.doc") { Task { await desk.copy(shot, app) } } }
            Button("Save", systemImage: "square.and.arrow.down") { Task { await desk.save(shot, app) } }
            Button("Share", systemImage: "square.and.arrow.up") { Task { await desk.share(shot, app) } }
        }
        if shot.work.use == .image { Section { Button("Use in a session", systemImage: "bubble.left.and.text.bubble.right") { Task { await desk.useInSession(shot, app) } } } }
    }
}
