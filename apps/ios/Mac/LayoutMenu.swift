import MisotoMotion
import MisotoTheme
import SwiftUI

/// Pictures of the ways to part the desk. A click on a place in one of them puts this pane there, and the others around it.
struct LayoutMenu: View {
    var pane: Int
    @Environment(AppModel.self) private var app
    @Environment(\.tellsSheet) private var tellsSheet
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let desk = app.desk, waiting = desk.tree.behind.count
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(90), spacing: 10), count: 3), spacing: 10) {
                ForEach(PaneLayout.allCases) { layout in
                    LayoutPicture(layout: layout, isOn: PaneTree(layout.node).lines(in: Self.trial).map(\.rect) == desk.tree.lines(in: Self.trial).map(\.rect)) { lay(layout, $0) }.disabled(!fits(layout))
                }
            }
            if waiting > 0 {
                Label { Text("\(waiting) more wait behind") } icon: { Image(systemName: "square.stack") }.font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
            }
        }
        .padding(14).fixedSize().onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { tellsSheet($0) }
        // One to six, as they stand here.
        .hears { event in
            guard let number = event.charactersIgnoringModifiers.flatMap(Int.init), PaneLayout.allCases.indices.contains(number - 1), event.modifierFlags.isDisjoint(with: [.command, .control]) else { return false }
            let layout = PaneLayout.allCases[number - 1]
            if fits(layout) { lay(layout, 0) }
            return true
        }
    }

    static let width: CGFloat = 90 * 3 + 10 * 2 + 14 * 2
    private static let trial = CGRect(x: 0, y: 0, width: 300, height: 200)

    private func fits(_ layout: PaneLayout) -> Bool {
        let size = app.desk.size, hides = UserDefaults.standard.bool(forKey: Sidebar.hidden)
        return PaneTree(layout.node).fits(CGSize(width: size.width + (hides ? 0 : app.desk.side), height: size.height))
    }

    private func lay(_ layout: PaneLayout, _ place: Int) {
        app.desk.choosesLayout = nil
        app.makeRoom(for: layout)
        app.lay(out: layout, with: pane, at: place)
    }
}

private struct LayoutPicture: View {
    var layout: PaneLayout
    var isOn: Bool
    var choose: (Int) -> Void
    @State private var over: Int?
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.misotoTheme) private var theme
    private static let size = CGSize(width: 90, height: 58)

    var body: some View {
        let frames = PaneTree(layout.node).frames(in: CGRect(origin: .zero, size: Self.size))
        ZStack(alignment: .topLeading) {
            ForEach(frames.keys.sorted(), id: \.self) { place in
                let frame = (frames[place] ?? .zero).insetBy(dx: 1.5, dy: 1.5)
                Button { choose(place) } label: {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(over == place ? Hue.blue.tint.ink.opacity(0.75) : theme.ink.opacity(isOn ? 0.3 : 0.13)).frame(width: frame.width, height: frame.height).contentShape(.rect)
                }
                .buttonStyle(.plain).onHover { over = $0 ? place : over == place ? nil : over }.offset(x: frame.minX, y: frame.minY)
                .accessibilityLabel(Text("\(Text(layout.name)), place \(place + 1)"))
            }
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading).opacity(isEnabled ? 1 : 0.35).help(Text(layout.name)).animation(Moves.pointer(true), value: over)
    }
}

extension PaneLayout {
    var name: LocalizedStringResource {
        switch self {
        case .one: "One pane"
        case .halves: "Two halves"
        case .third: "One third and two thirds"
        case .columns: "Three columns"
        case .stacked: "One and two below each other"
        case .quarters: "Four quarters"
        }
    }
}
