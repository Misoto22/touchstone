import MisotoTheme
import SwiftUI

/// How a sheet is left. On the Mac it is always the same sign, and Escape.
enum Leaves { case cancel, close, done }

/// A page of a sheet, on one quiet sheet of paper: no bar, no lines. What is chosen stands at its foot, beside the button that does it.
struct SheetPage<Choice: View, Action: View, Foot: View, Content: View>: View {
    var title: Text
    var leaves: Leaves?
    var spacing: CGFloat = Space.section
    @ViewBuilder var content: Content
    @ViewBuilder var choice: Choice
    @ViewBuilder var action: Action
    @ViewBuilder var foot: Foot
    @State private var heights = [0: CGFloat(0), 1: 0, 2: 0]
    @Environment(\.isPanel) private var isPanel
    @Environment(\.tellsSheet) private var tellsSheet
    @Environment(\.dismiss) private var dismiss
    @Environment(\.misotoTheme) private var theme

    static var edge: CGFloat { 24 }

    var body: some View { sheet.environment(\.pageName, nil) }

    @ViewBuilder
    private var sheet: some View {
        let edge = isPanel ? 16 : Self.edge
        VStack(spacing: 0) {
            if !isPanel {
                HStack(spacing: 4) {
                    if leaves == nil { Button("Back", systemImage: "chevron.left") { dismiss() }.buttonStyle(BarSign()).padding(.leading, -9) }
                    title.font(.system(size: 15, weight: .semibold)).foregroundStyle(theme.ink).lineLimit(1)
                    Spacer(minLength: 12)
                    if leaves != nil { Button("Close", systemImage: "xmark") { dismiss() }.buttonStyle(BarSign(size: 12)).keyboardShortcut(.cancelAction).padding(.trailing, -9) }
                }
                .frame(height: 20).padding(.horizontal, edge).padding(.top, edge).tellsHeight { heights[0] = $0 }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: min(spacing, 24)) { content }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, edge).padding(.top, 16).padding(.bottom, isPanel ? 16 : edge).tellsHeight { heights[1] = $0 }
            }
            .scrollIndicators(.never).scrollEdgeEffectHidden(true, for: .all).scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 0) {
                foot
                if Choice.self != EmptyView.self || Action.self != EmptyView.self {
                    HStack(spacing: 10) {
                        choice
                        Spacer(minLength: 12)
                        action.labelStyle(.titleOnly).buttonStyle(.prominent)
                    }
                    .padding(.horizontal, edge).padding(.bottom, edge)
                }
            }
            .tellsHeight { heights[2] = $0 }
        }
        .onChange(of: heights.values.reduce(0, +), initial: true) { if $1 > 0 { tellsSheet($1) } }
        // Also when one comes back to it.
        .onAppear { tellsSheet(heights.values.reduce(0, +)) }
        .navigationBarBackButtonHidden().toolbar(removing: .title).toolbarVisibility(.hidden, for: .automatic)
    }
}

extension View {
    /// What is chosen from a button, in a small panel at that button.
    func choosing(_ isOpen: Binding<Bool>, width: CGFloat = 300, @ViewBuilder from content: @escaping () -> some View) -> some View {
        modifier(HangsPanel(isOpen: isOpen, width: width, panel: content))
    }

    /// Rows below each other lie on the page itself, and begin where its titles do.
    func rows() -> some View { glidesUnderPointer().environment(\.hasLines, false).padding(.horizontal, -Space.margin).padding(.vertical, -Ground.above) }
    /// Where something is looked for: a thin line around it says that it can be written in.
    func seeking() -> some View { modifier(Seeking()) }
    /// Where something longer is written: the sheet is what it is written on.
    func writing() -> some View { font(.system(size: 16)) }

    fileprivate func tellsHeight(_ tell: @escaping (CGFloat) -> Void) -> some View { onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { tell($0) } }
}

private struct HangsPanel<Panel: View>: ViewModifier {
    @Binding var isOpen: Bool
    var width: CGFloat
    var panel: () -> Panel
    @State private var anchor = MenuAnchor(isPanel: true)

    func body(content: Content) -> some View {
        content.background { PanelAnchorPoint(isOpen: $isOpen, anchor: anchor, width: width, content: panel().environment(\.leavesPanel) { isOpen = false }) }
    }
}

private struct Seeking: ViewModifier {
    @Environment(\.misotoTheme) private var theme

    func body(content: Content) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(theme.secondaryInk)
            content.textFieldStyle(.plain).font(.system(size: 13))
        }
        .padding(.horizontal, 10).frame(height: 32).overlay { RoundedRectangle(cornerRadius: Ground.corner, style: .continuous).strokeBorder(theme.hairline, lineWidth: 1) }
    }
}

/// The height of a sheet is that of what is in it, as far as there is room.
struct AsTallAsItsContent: ViewModifier {
    var width: CGFloat = 580
    var most: CGFloat = 680
    @State private var height: CGFloat = 320
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content.frame(width: width, height: min(max(height, 120), most)).environment(\.tellsSheet, TellsHeight(id: id) { if $0 > 0, $0 != height { height = $0 } })
    }
}

/// Takes the height of the page that is in front. What a navigation shows is not heard of in another way.
/// Two are the same if they tell the same sheet, or a panel that opens from a sheet would give it its own height.
struct TellsHeight: Equatable {
    var id: UUID?
    var tell: @MainActor (CGFloat) -> Void = { _ in }
    @MainActor func callAsFunction(_ height: CGFloat) { tell(height) }
    static func == (one: Self, other: Self) -> Bool { one.id == other.id }
}

extension EnvironmentValues { @Entry var tellsSheet = TellsHeight() }

/// What a form is for, as a button beside the one that sends it.
struct Chooser<Label: View>: View {
    var isOpen: Bool
    @ViewBuilder var label: Label
    @State private var isOver = false
    @Environment(\.misotoTheme) private var theme
    static var mark: CGFloat { 20 }

    var body: some View {
        HStack(spacing: 7) {
            label
            if isOpen { Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(theme.secondaryInk) }
        }
        .padding(.horizontal, 8).frame(height: 30).background(theme.ink.opacity(isOver ? 0.07 : 0), in: .rect(cornerRadius: Ground.corner, style: .continuous)).contentShape(.rect)
        .padding(.leading, -8).onHover { isOver = $0 }.animation(Moves.pointer(isOver), value: isOver)
    }
}
