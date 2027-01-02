import MisotoTheme
import SwiftUI

/// The machines, one below the other, with the same measure of each below the one of the others.
struct MachineShelf<Each: View>: View {
    @ViewBuilder var cards: Each
    var body: some View { VStack(spacing: 0) { cards }.rows() }
}

/// A machine with what it is busy with.
struct MachineCard: View {
    var machine: Machine
    /// Nil until it was asked, or where it does not say.
    var now: VitalsNow?
    private static let meter: CGFloat = 88, slots = 4

    var body: some View {
        let stand = MachineStand(machine: machine, now: now), isRead = machine.problem.isEmpty && machine.read != nil
        Row(title: Text(verbatim: machine.name), way: .on) { MachineIcon(machine: machine) } detail: { stand.detail.lineLimit(1) } end: {
            ViewThatFits(in: .horizontal) {
                measures(stand, Self.slots)
                measures(stand, 2)
            }
            .opacity(isRead ? 1 : 0).accessibilityHidden(!isRead)
        } under: {}
        .padding(.vertical, 4)
    }

    private func measures(_ stand: MachineStand, _ most: Int) -> some View {
        HStack(spacing: 20) {
            ForEach(0..<most, id: \.self) { place in
                Group { if place < stand.meters.count { Meter(share: stand.meters[place].share, measure: stand.meters[place].measure) } else { Color.clear.frame(height: 1) } }.frame(width: Self.meter)
            }
            // Its place is kept where it is not known.
            Text(verbatim: stand.celsius.map { "\(Int($0))°" } ?? "").font(.app(.footnote).monospacedDigit()).frame(width: 28, alignment: .trailing)
        }
    }
}
