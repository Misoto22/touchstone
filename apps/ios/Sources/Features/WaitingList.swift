import MisotoMotion
import MisotoTheme
import SwiftUI

/// What was said to a session and waits for its turn, over the field it was written in: in the order in which it goes in. It can be
/// moved by its mark, written anew, sent at once, or taken back.
struct WaitingList: View {
    var waiting: [TalksWaiting]
    /// Just said, and not there yet.
    var joining: String?
    /// Words can go into what the session does now.
    var canJoin: Bool
    @Binding var problem: String?
    /// Takes words that could not be changed any more.
    var giveBack: (String) -> Void
    @Environment(AppModel.self) private var app
    @State private var order: [Int]?
    @State private var held: Held?
    @State private var editing: Int?
    @State private var height: CGFloat = 0
    @Environment(\.misotoTheme) private var theme

    private struct Held { var id: Int, from: Int, moved: CGFloat }

    private static let line = Ground.touch, most = line * 4.5

    private var shown: [TalksWaiting] {
        guard let order else { return waiting }
        let known = Dictionary(waiting.map { ($0.id, $0) }) { $1 }
        return order.compactMap { known[$0] } + waiting.filter { !order.contains($0.id) }
    }

    var body: some View {
        let shown = shown
        ScrollView {
            VStack(spacing: 0) {
                ForEach(shown) { each in
                    WaitingLine(
                        waiting: each, canJoin: canJoin, isEditing: editing == each.id, isHeld: held?.id == each.id, edit: { editing = $0 ? each.id : nil }, rewrite: { text in await change(each, text: text) }, join: { await change(each, now: true) }, takeBack: { await takeBack(each) },
                        move: shown.count > 1 ? { by in Task { await put(each, at: (shown.firstIndex(of: each) ?? 0) + by) } } : nil
                    ) { handle(each) }
                    .frame(minHeight: Self.line)
                    .offset(y: held?.id == each.id ? shift(each) : 0).zIndex(held?.id == each.id ? 1 : 0)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .bottom)))
                }
                if let joining {
                    HStack(spacing: 8) {
                        Spinner(size: 16).frame(width: 24)
                        Text(verbatim: joining).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8).frame(height: Self.line).transition(.opacity)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).scrollDisabled(held != nil).scrollEdgeEffectHidden(true, for: .all)
        .frame(height: min(max(height, Self.line), Self.most)).padding(.vertical, 4).padding(.horizontal, 4)
        .floats(in: .rect(cornerRadius: Ground.composer, style: .continuous))
        .animation(Moves.room, value: waiting.map(\.id)).animation(Moves.room, value: editing).animation(Moves.room, value: joining)
        .accessibilityElement(children: .contain).accessibilityIdentifier("waiting")
    }

    private func handle(_ each: TalksWaiting) -> some View {
        Group {
            switch each.state {
            case .failed, .unsure: Image(systemName: each.state == .failed ? "exclamationmark.triangle" : "questionmark.circle").foregroundStyle((each.state == .failed ? Hue.red : .amber).words)
            default: Image(systemName: waiting.count > 1 ? "line.3.horizontal" : "clock").foregroundStyle(theme.colors.tertiaryInk).contentTransition(.symbolEffect(.replace))
            }
        }
        .font(.system(size: 12, weight: .medium)).frame(width: 24, height: Self.line).contentShape(.rect)
        .gesture(moving(each), isEnabled: waiting.count > 1 && editing == nil).accessibilityHidden(true)
    }

    // MARK: moving

    private func moving(_ each: TalksWaiting) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { drag in
                let all = order ?? waiting.map(\.id)
                guard let at = all.firstIndex(of: each.id) else { return }
                if held == nil { (order, held) = (all, Held(id: each.id, from: at, moved: 0)) }
                guard let from = held?.from else { return }
                held?.moved = drag.translation.height
                let to = min(max(from + Int((drag.translation.height / Self.line).rounded()), 0), all.count - 1)
                guard to != at else { return }
                var next = all
                next.insert(next.remove(at: at), at: to)
                withAnimation(Moves.choice) { order = next }
            }
            .onEnded { _ in
                let to = order?.firstIndex(of: each.id), from = held?.from
                withAnimation(Moves.choice) { held = nil }
                guard let to, to != from else { return order = nil }
                Task { await put(each, at: to) }
            }
    }

    /// It stays under the finger, whichever line it belongs to by now.
    private func shift(_ each: TalksWaiting) -> CGFloat {
        guard let held, let at = order?.firstIndex(of: each.id) else { return 0 }
        return held.moved - CGFloat(at - held.from) * Self.line
    }

    private func put(_ each: TalksWaiting, at place: Int) async {
        guard waiting.indices.contains(place) else { return }
        var next = (order ?? waiting.map(\.id)).filter { $0 != each.id }
        next.insert(each.id, at: place)
        withAnimation(Moves.choice) { order = next }
        await change(each, place: place)
        order = nil
    }

    // MARK: changing

    private func change(_ each: TalksWaiting, text: String? = nil, place: Int? = nil, now: Bool = false) async {
        problem = await whyRefused { try await app.client?.perform(.rewrite(number: each.id, text: text, place: place, now: now)) }
        // It went in while it was written anew. What was written is not lost.
        if problem != nil, let text { giveBack(text) }
        editing = nil
        await app.readTalks()
    }

    private func takeBack(_ each: TalksWaiting) async {
        problem = await whyRefused { try await app.client?.perform(.takeBack(number: each.id)) }
        await app.readTalks()
    }
}

private struct WaitingLine<Handle: View>: View {
    var waiting: TalksWaiting
    var canJoin: Bool
    var isEditing: Bool
    var isHeld: Bool
    var edit: (Bool) -> Void
    var rewrite: (String) async -> Void
    var join: () async -> Void
    var takeBack: () async -> Void
    /// Nil where there is nothing to pass by.
    var move: ((Int) -> Void)?
    @ViewBuilder var handle: Handle
    @State private var text = ""
    @State private var isGoing = false
    @FocusState private var isWriting: Bool
    @Environment(\.misotoTheme) private var theme

    private var canChange: Bool { [.waiting, .failed].contains(waiting.state) }

    var body: some View {
        HStack(alignment: isEditing ? .top : .center, spacing: 8) {
            handle
            if isEditing {
                TextField(text: $text, axis: .vertical) { Text("Waits for its turn") }.font(.app(.subheadline)).foregroundStyle(theme.ink).lineLimit(1...6).focused($isWriting).sendsOnReturn(save).padding(.vertical, 9)
                mark("xmark", "Cancel") { edit(false) }
                mark("checkmark", "Save", action: save)
            } else {
                Text(verbatim: waiting.text).font(.app(.subheadline)).foregroundStyle(theme.ink).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
                if let files = waiting.files, files > 0 { HStack(spacing: 3) { Image(systemName: "paperclip"); Text(files, format: .number) }.fixedSize().accessibilityElement(children: .combine).font(.app(.caption)).foregroundStyle(theme.secondaryInk) }
                if !why.isEmpty { Text(verbatim: why).font(.app(.caption)).foregroundStyle(waiting.state == .failed ? Hue.red.words : theme.secondaryInk).lineLimit(1) }
                HStack(spacing: 0) {
                    if canChange, canJoin, waiting.later { mark("arrow.up", "Send now") { does(join) } }
                    if canChange { mark("pencil", "Edit", action: begin) }
                    mark("xmark", "Take back") { does(takeBack) }
                }
                .opacity(isGoing ? 0 : 1).overlay { if isGoing { Spinner(size: 16) } }
            }
        }
        .padding(.horizontal, 4)
        .background { RoundedRectangle(cornerRadius: Ground.composer - 4, style: .continuous).fill(isHeld ? AnyShapeStyle(theme.colors.surface) : AnyShapeStyle(.clear)).shadow(color: .black.opacity(isHeld ? 0.12 : 0), radius: 8, y: 2) }
        .contentShape(.rect)
        .accessibilityElement(children: .contain)
        .accessibilityActions {
            if let move {
                Button("Move up") { move(-1) }
                Button("Move down") { move(1) }
            }
        }
        .allowsHitTesting(!isGoing)
    }

    private var why: String {
        switch waiting.state {
        case .unsure: String(localized: "It may have gone in")
        case .failed where waiting.problem.isEmpty: String(localized: "Did not go in")
        default: waiting.problem
        }
    }

    private func begin() {
        text = waiting.text
        edit(true)
        isWriting = true
        // The field is there only now.
        Task { isWriting = true }
    }

    private func save() {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, words != waiting.text else { return edit(false) }
        does { await rewrite(words) }
    }

    private func does(_ act: @escaping () async -> Void) {
        isGoing = true
        Task { await act(); isGoing = false }
    }

    private func mark(_ symbol: String, _ name: LocalizedStringResource, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(theme.secondaryInk).frame(width: Ground.button, height: Ground.touch).contentShape(.rect) }
            .buttonStyle(.plain).help(Text(name)).accessibilityLabel(Text(name))
    }
}
