import MisotoComponents
import MisotoTheme
import SwiftUI

/// The machines, one below the other.
struct MachineShelf<Cards: View>: View {
    @ViewBuilder var cards: Cards
    var body: some View { VStack(spacing: Space.gap) { cards } }
}

/// The rows of a card, one below the other, with a line between them.
struct Lines<Rows: View>: View {
    var count: Int
    var inset: CGFloat
    @ViewBuilder var rows: Rows

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: rows) { all in
                ForEach(all) { row in
                    if row.id != all.first?.id { Between(inset: inset) }
                    row.transition(.blurReplace)
                }
            }
        }
    }
}

/// Where else one can go from a page.
struct Elsewhere<Rows: View>: View {
    var title: LocalizedStringResource
    @ViewBuilder var rows: Rows
    init(_ title: LocalizedStringResource, @ViewBuilder rows: () -> Rows) { (self.title, self.rows) = (title, rows()) }
    var body: some View { RowSection(title) { rows } }
}

/// A machine with what it is busy with.
struct MachineCard: View {
    var machine: Machine
    /// Nil until it was asked, or where it does not say.
    var now: VitalsNow?
    @Environment(\.misotoTheme) private var theme
    @Environment(\.dynamicTypeSize) private var size

    private var stand: MachineStand { MachineStand(machine: machine, now: now) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.gap) {
            HStack(spacing: Space.gap) {
                MachineIcon(machine: machine, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: machine.name).font(.app(.headline)).foregroundStyle(theme.ink)
                    stand.detail.font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).oneLine()
                }
                Spacer(minLength: 0)
                if let celsius = stand.celsius {
                    Label { Text(verbatim: "\(Int(celsius))°") } icon: { Image(systemName: "thermometer.medium").imageScale(.small) }
                        .font(.app(.subheadline).monospacedDigit()).foregroundStyle(theme.secondaryInk).labelIconToTitleSpacing(3)
                }
                Chevron()
            }
            if machine.problem.isEmpty, machine.read != nil {
                let meters = stand.meters
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.gap), count: size.isAccessibilitySize ? 1 : 4)) {
                    ForEach(meters, id: \.measure) { Meter(share: $0.share, measure: $0.measure) }
                }
            }
        }
        .padding(Space.margin).card().contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
