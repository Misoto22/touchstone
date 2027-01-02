import MisotoMotion
import MisotoTheme
import SwiftUI

enum PaneHead {
    /// What the buttons of the window take of the first one where no sidebar is under them.
    static let signs: CGFloat = 124
}

/// Where the page of a pane is, at the left of its head. Which pane has the keys is told by its ink.
struct PaneName: View {
    var pane: Pane
    var around: PaneAround
    @Environment(AppModel.self) private var app

    var body: some View {
        let front = pane.bars.front(at: app[pane.way].last), isShared = app.desk.isShared
        HStack(spacing: 0) {
            if around.isFolded { PaneTabs() } else {
                // The first page of a part has its name at its head, and needs it here only to be told from others.
                Crumbs(place: front?.place, name: front?.name.words ?? Text("Empty")).opacity(front?.place == nil && !isShared ? 0 : 1).padding(.leading, 6)
                Spacer(minLength: 8)
            }
        }
        .padding(.leading, 8).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if let leave = front?.leave { Color.clear.goesBack { leave() } } }
        // All that is free of words and buttons. Alone in the bar of the window, it moves the window.
        .background { if isShared || !around.isAtTop { PaneHandle(way: pane.way, name: front?.name.words ?? Text("Empty"), symbol: front?.place?.symbol ?? app.tab.sign) } }
        .environment(\.way, pane.way).animation(Moves.choice, value: app.side)
    }
}

/// What that page has to offer, how the desk is parted, and the end of the pane. It says how wide it is.
struct PaneSigns: View {
    var pane: Pane
    var around: PaneAround
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var desk = app.desk
        let front = pane.bars.front(at: app[pane.way].last)
        HStack(spacing: 2) {
            front?.items.menusLikeButtons()
            Button("Layouts", systemImage: "rectangle.split.2x1") { desk.choosesLayout = desk.choosesLayout == pane.id ? nil : pane.id }.help(Text("Layouts"))
                .choosing(Binding { desk.choosesLayout == pane.id } set: { if !$0, desk.choosesLayout == pane.id { desk.choosesLayout = nil } }, width: LayoutMenu.width) { LayoutMenu(pane: pane.id) }
            if desk.whole == pane.id { Button("Back to its place", systemImage: "arrow.down.right.and.arrow.up.left") { app.fillDesk() }.buttonStyle(BarSign(size: 12)).help(Text("Back to its place")) }
            if desk.isShared { Button("Close", systemImage: "xmark") { app.close(pane.way) }.buttonStyle(BarSign(size: 12)).help(Text("Close this pane")) }
        }
        .buttonStyle(BarSign()).padding(.trailing, 10).fixedSize()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { around.signs = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing).environment(\.way, pane.way)
    }
}

/// Where a pane is taken, or a session in a window of its own. Two clicks let it fill the desk.
struct PaneHandle: NSViewRepresentable {
    var way: Way
    var name: Text
    var symbol: String
    @Environment(AppModel.self) private var app

    func makeNSView(context _: Context) -> Pad { Pad() }
    func updateNSView(_ pad: Pad, context _: Context) { pad.owner = self }

    final class Pad: NSView {
        var owner: PaneHandle?
        private var from: NSPoint?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            from = event.locationInWindow
            if event.clickCount == 2, let owner, owner.way.pane != nil { owner.app.fillDesk(owner.way) }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let from, let owner, hypot(event.locationInWindow.x - from.x, event.locationInWindow.y - from.y) > 4 else { return }
            self.from = nil
            let thing: Carry.Thing = switch owner.way { case .window(let key): .talk(key); default: .pane(owner.way.pane ?? 0) }
            owner.app.desk.carry.take(thing, name: owner.name, symbol: owner.symbol, in: owner.app)
        }

        override func mouseUp(with _: NSEvent) { from = nil }
    }
}

/// Where the window is too narrow for panes beside each other, one is seen and the others are a click away.
private struct PaneTabs: View {
    @Environment(AppModel.self) private var app
    @Namespace private var tabs

    var body: some View {
        let desk = app.desk
        HStack(spacing: 2) {
            ForEach(desk.tree.all.compactMap(desk.pane)) { pane in PaneTab(pane: pane, isOn: desk.shown(app.side) == pane.id, space: tabs) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }
}

private struct PaneTab: View {
    var pane: Pane
    var isOn: Bool
    var space: Namespace.ID
    @State private var isOver = false
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let front = pane.bars.front(at: app[pane.way].last), shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Button { app.go(to: pane.way) } label: {
            (front?.name.words ?? Text("Empty")).foregroundStyle(isOn ? theme.ink : theme.secondaryInk).lineLimit(1)
                .font(.app(.footnote)).padding(.leading, 8).padding(.trailing, isOver ? 24 : 8).frame(minWidth: 30, maxWidth: 190).frame(height: 28)
                .background { if isOn { shape.fill(theme.ink.opacity(0.08)).matchedGeometryEffect(id: "on", in: space) } else { shape.fill(theme.ink.opacity(isOver ? 0.04 : 0)) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
        .overlay(alignment: .trailing) {
            if isOver {
                Button { app.close(pane.way) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 20, height: 20).contentShape(.rect) }
                    .buttonStyle(.plain).foregroundStyle(theme.secondaryInk).padding(.trailing, 3).accessibilityLabel(Text("Close this pane"))
            }
        }
        .onHover { isOver = $0 }.animation(Moves.pointer(isOver), value: isOver)
    }
}
