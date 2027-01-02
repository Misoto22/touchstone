import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Light or dark, the typeface and its size, with a page in small that shows what becomes of it.
struct LookSettings: View {
    @State private var look = Look.chosen
    @Namespace private var space
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.section) {
                HStack(spacing: 12) { ForEach(Look.Mode.allCases, id: \.self, content: mode) }
                sample
                VStack(alignment: .leading, spacing: Space.gap) {
                    Text("Font").font(.app(.section)).foregroundStyle(theme.ink)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 12) { ForEach(Look.Face.allCases, id: \.self, content: face) }
                }
                VStack(alignment: .leading, spacing: Space.gap) {
                    Text("Text size").font(.app(.section)).foregroundStyle(theme.ink)
                    HStack(spacing: 14) {
                        Text(verbatim: "A").font(.system(size: 14, weight: .medium))
                        Slider(value: Binding { Double(Look.Size.allCases.firstIndex(of: look.size) ?? 1) } set: { look.size = Look.Size.allCases[Int($0.rounded())] }, in: 0...Double(Look.Size.allCases.count - 1), step: 1)
                            .tint(theme.accent).accessibilityLabel(Text("Text size"))
                        Text(verbatim: "A").font(.system(size: 24, weight: .medium))
                    }
                    .foregroundStyle(theme.ink).padding(Space.margin).card()
                    Text("On top of the text size of the system.").font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
                }
            }
            .padding(Space.margin)
        }
        .sheetGround().navigationTitle("Appearance").toolbarTitleDisplayMode(.inline)
        .onChange(of: look) { look.choose() }
        .sensoryFeedback(.selection, trigger: look)
    }

    private func mode(_ mode: Look.Mode) -> some View {
        choice(mode == look.mode, in: "mode") { look.mode = mode } label: {
            VStack(spacing: 10) {
                HStack(spacing: 0) {
                    if mode != .dark { page(.light) }
                    if mode != .light { page(.dark) }
                }
                .frame(height: 84).clipShape(.rect(cornerRadius: 12, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.hairline) }
                Label(mode.title, systemImage: mode.symbol).font(.app(.footnote, .semibold, most: 1.3)).foregroundStyle(theme.ink).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(10)
        }
    }

    /// A page in small.
    private func page(_ scheme: ColorScheme) -> some View {
        let ink = scheme == .dark ? Color.white : .black
        return VStack(alignment: .leading, spacing: 6) {
            Capsule().fill(theme.accent).frame(width: 22, height: 6)
            ForEach(0..<3, id: \.self) { Capsule().fill(ink.opacity(0.2)).frame(maxWidth: $0 == 2 ? 20 : .infinity).frame(height: 5) }
            Spacer(minLength: 0)
        }
        .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).background(scheme == .dark ? Color(white: 0.09) : .white)
    }

    private func face(_ face: Look.Face) -> some View {
        choice(face == look.face, in: "face") { look.face = face } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "Aa 你好").font(face.design.map { .system(size: 24, weight: .semibold, design: $0) } ?? .custom("Figtree", fixedSize: 24).weight(.semibold)).foregroundStyle(theme.ink)
                Text(face.title).font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func choice(_ isChosen: Bool, in group: String, act: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button { withAnimation(Moves.choice) { act() } } label: {
            label().card().overlay {
                if isChosen { RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous).strokeBorder(theme.accent, lineWidth: Ground.ring).matchedGeometryEffect(id: group, in: space) }
            }
        }
        .buttonStyle(Pressable()).accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var sample: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("The tests pass again").font(.app(.headline)).foregroundStyle(theme.ink)
            Text("The cart waited for an answer that never came. It gives up after ten seconds now.").font(.app(.body)).foregroundStyle(theme.secondaryInk)
        }
        .id(look).transition(.opacity)
        .padding(Space.margin).frame(maxWidth: .infinity, alignment: .leading).card()
        .animation(Moves.news, value: look)
    }
}

extension Look.Mode {
    var title: LocalizedStringResource { switch self { case .system: "System"; case .light: "Light"; case .dark: "Dark" } }
    var symbol: String { switch self { case .system: "circle.lefthalf.filled"; case .light: "sun.max"; case .dark: "moon" } }
}

extension Look.Face {
    var title: LocalizedStringResource { switch self { case .touchstone: "Touchstone"; case .system: "System"; case .rounded: "Rounded"; case .serif: "Serif" } }
}
