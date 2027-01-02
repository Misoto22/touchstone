import MisotoMotion
import MisotoTheme
import SwiftUI

/// Over the field of a session: how far it is with what it wants to do, and what of that it does now. It opens into the whole list.
struct PlanLine: View {
    var plan: TalkPlan
    /// It works. Where it does not, nothing of it is going.
    var isRunning: Bool
    @Binding var isOpen: Bool
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let current = plan.tasks.first { $0.state == .going }, done = plan.tasks.count { $0.state == .done }
        Button { withAnimation(Moves.room) { isOpen.toggle() } } label: {
            HStack(spacing: 6) {
                PlanRing(share: Double(done) / Double(max(plan.tasks.count, 1))).frame(width: 16)
                Text("\(done) of \(plan.tasks.count)").monospacedDigit().foregroundStyle(theme.ink).contentTransition(.numericText()).fixedSize()
                if let current, isRunning, !isOpen { Text(verbatim: current.now.isEmpty ? current.title : current.now).foregroundStyle(theme.secondaryInk).lineLimit(1).melts(with: current) }
                Image(systemName: "chevron.up").font(.app(.caption2, .semibold)).foregroundStyle(theme.colors.tertiaryInk).rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .font(.app(.footnote, .medium)).padding(.horizontal, 12).frame(height: 32)
            .floats(in: .capsule).frame(minHeight: Ground.touch).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityIdentifier("plan").accessibilityLabel(Text("Plan")).accessibilityValue(Text("\(done) of \(plan.tasks.count)"))
    }
}

/// All of it, each with how it stands.
struct PlanCard: View {
    var plan: TalkPlan
    var isRunning: Bool
    @State private var height: CGFloat = 0
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { ForEach(Array(plan.tasks.enumerated()), id: \.offset) { at, task in line(task).id(at) } }
                    .padding(.vertical, 8).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
            .onAppear { if let at = plan.tasks.firstIndex(where: { $0.state == .going }) { scroll.scrollTo(at, anchor: .center) } }
        }
        .frame(height: min(max(height, 30), 260)).frame(maxWidth: .infinity)
        .floats(in: .rect(cornerRadius: Ground.composer, style: .continuous)).accessibilityElement(children: .contain)
    }

    private func line(_ task: TalkTask) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Group {
                if task.state == .going, isRunning { Spinner(size: 13).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 } } else {
                    Image(systemName: task.state == .done ? "checkmark.circle.fill" : "circle").foregroundStyle(task.state == .done ? Hue.green.words : theme.colors.tertiaryInk).contentTransition(.symbolEffect(.replace))
                }
            }
            .font(.app(.footnote)).frame(width: 16)
            Text(verbatim: task.state == .going && isRunning && !task.now.isEmpty ? task.now : task.title).font(.app(.subheadline, task.state == .going ? .medium : .regular)).foregroundStyle(task.state == .done ? theme.secondaryInk : theme.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.margin).padding(.vertical, 5).animation(Moves.news, value: task.state)
        .accessibilityElement(children: .combine).accessibilityValue(task.state == .done ? Text("Done") : Text(verbatim: ""))
    }
}

private struct PlanRing: View {
    var share: Double
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Circle().stroke(theme.ink.opacity(0.14), lineWidth: 2.5)
            .overlay { Circle().trim(from: 0, to: share).stroke(Hue.green.tint.ink, style: .init(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90)) }
            .frame(width: 13, height: 13).animation(Moves.news, value: share)
    }
}
