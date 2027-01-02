import AppKit
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Anything of any project, a few letters away: written, chosen with the arrows, opened with Return.
struct SearchLayer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.misotoTheme) private var theme
    @State private var words = ""
    @State private var kind = FindKind.all
    /// What was pointed at or gone to. Until then it is the first, also when more is found.
    @State private var picked: String?
    @FocusState private var isWriting: Bool
    @Namespace private var space
    private static let edge: CGFloat = 24

    var body: some View {
        let groups = app.find(words, kind), items = groups.flatMap(\.items), chosen = items.contains { $0.id == picked } ? picked : items.first?.id
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(theme.secondaryInk)
                TextField("Search", text: $words).textFieldStyle(.plain).font(.system(size: 16)).focused($isWriting).accessibilityIdentifier("search")
                if app.isLookingThroughSayings { Spinner(size: 16).transition(.opacity) }
                Button("Close", systemImage: "xmark") { dismiss() }.buttonStyle(BarSign(size: 12)).keyboardShortcut(.cancelAction).padding(.trailing, -9)
            }
            .padding(.horizontal, Self.edge).frame(height: 56)
            kinds.padding(.horizontal, Self.edge - 10).padding(.bottom, 12)
            line
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups) { group in
                            head(group)
                            ForEach(group.items) { item in
                                Button { open(item) } label: { row(item, isOn: item.id == chosen) }.buttonStyle(.plain)
                                    .onHover { if $0 { picked = item.id } }.accessibilityAddTraits(item.id == chosen ? .isSelected : [])
                            }
                        }
                        if groups.isEmpty { if app.isLookingThroughSayings { LooksThroughSayings() } else { nothing } }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 12).animation(Moves.key, value: chosen)
                }
                .scrollIndicators(.never)
                .hears { press($0, items, chosen, reader) }
            }
            line
            keys
        }
        .onAppear { isWriting = true }
        .onChange(of: words) { picked = nil }.onChange(of: kind) { picked = nil }
        .follows(.projects, .talks, .control)
        .task(id: words) { await app.seek(words) }
    }

    private var line: some View { Rectangle().fill(theme.hairline).frame(height: 1) }

    private var kinds: some View {
        HStack(spacing: 2) {
            ForEach(FindKind.allCases, id: \.self) { each in
                let isOn = each == kind
                Button { kind = each } label: {
                    Text(each.name).font(.system(size: 13, weight: isOn ? .medium : .regular)).foregroundStyle(isOn ? theme.ink : theme.secondaryInk).lineLimit(1).fixedSize()
                        .padding(.horizontal, 10).frame(height: 28).background { if isOn { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.ink.opacity(0.08)).matchedGeometryEffect(id: "kind", in: space) } }.contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .animation(Moves.choice, value: kind)
    }

    private func head(_ group: FindingGroup) -> some View {
        HStack {
            Text(group.title).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if group.count > group.items.count, kind == .all, group.kind != .all { Button { kind = group.kind } label: { Text("All \(group.count)") }.buttonStyle(.plain) }
        }
        .font(.system(size: 12)).foregroundStyle(theme.secondaryInk).padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 6)
    }

    private func row(_ item: Finding, isOn: Bool) -> some View {
        HStack(spacing: 10) {
            FindingMark(mark: item.mark, size: 20)
            Text(verbatim: item.title).foregroundStyle(theme.ink).lineLimit(1).layoutPriority(1)
            if !item.note.isEmpty { Text(verbatim: item.note).foregroundStyle(theme.secondaryInk).lineLimit(1) }
            Spacer(minLength: 12)
            if let hue = item.hue { Circle().fill(hue.tint.ink).frame(width: 6, height: 6) }
            if isOn { Image(systemName: "return").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.secondaryInk) } else if !item.end.isEmpty { Text(verbatim: item.end).font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.secondaryInk).lineLimit(1) }
        }
        .font(.system(size: 14)).padding(.horizontal, 12).frame(height: 38)
        .background { if isOn { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.ink.opacity(0.07)).matchedGeometryEffect(id: "row", in: space) } }.contentShape(.rect)
    }

    private var nothing: some View {
        VStack(spacing: 6) {
            (words.isEmpty ? Text("Nothing here yet") : Text("Nothing has “\(words)” in it")).font(.system(size: 14)).foregroundStyle(theme.ink)
            if kind != .all { Button("Look everywhere") { kind = .all }.buttonStyle(.quiet).padding(.top, 6) }
        }
        .frame(maxWidth: .infinity).padding(.top, 96)
    }

    private var keys: some View {
        HStack(spacing: 18) {
            key("Open", "↩")
            key("Open beside", "⌘", "↩")
            key("Move", "↑", "↓")
            key("Change type", "⇥")
            Spacer(minLength: 0)
            key("Close", "esc")
        }
        .padding(.horizontal, Self.edge).frame(height: 44)
    }

    private func key(_ name: LocalizedStringResource, _ signs: String...) -> some View {
        HStack(spacing: 6) {
            Text(name)
            KeyCaps(signs: signs)
        }
        .font(.system(size: 12)).foregroundStyle(theme.secondaryInk).accessibilityHidden(true)
    }

    private func press(_ event: NSEvent, _ items: [Finding], _ chosen: String?, _ reader: ScrollViewProxy) -> Bool {
        // Letters that are still being put together have these keys for themselves.
        if let editor = event.window?.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        let at = items.firstIndex { $0.id == chosen }
        func move(_ by: Int) {
            guard !items.isEmpty else { return }
            let next = items[((at ?? 0) + by + items.count) % items.count].id
            picked = next
            withAnimation(Moves.key) { reader.scrollTo(next) }
        }
        func turn(_ by: Int) {
            let all = FindKind.allCases
            kind = all[((all.firstIndex(of: kind) ?? 0) + by + all.count) % all.count]
        }
        switch event.keyCode {
        case 126: move(-1)
        case 125: move(1)
        case 48: turn(event.modifierFlags.contains(.shift) ? -1 : 1)
        case 123 where words.isEmpty: turn(-1)
        case 124 where words.isEmpty: turn(1)
        case 36, 76: if let at { open(items[at], isBeside: event.modifierFlags.contains(.command)) }
        default: return false
        }
        return true
    }

    private func open(_ item: Finding, isBeside: Bool = Pointer.wantsBeside) {
        dismiss()
        if isBeside, case .page(_, let places) = item.way, let place = places.last { app.makeRoom(); app.open(beside: place) } else { app.follow(item, openURL) }
    }
}
