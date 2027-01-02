import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// How much was done: the commits of each of the last weeks. A touch on a week reads it.
struct Pace: View {
    var weeks: [DevelopmentWeek]
    /// The week that is read, this one until somebody chooses.
    @State private var chosen: Date?
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        if let last = weeks.last, weeks.contains(where: { $0.commits > 0 }) {
            let index = weeks.firstIndex { $0.start == chosen } ?? weeks.count - 1, week = weeks[index]
            VStack(alignment: .leading, spacing: Space.title) {
                SectionTitle(title: Text("Development"), note: Text("last \(weeks.count) weeks"))
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .lastTextBaseline, spacing: 8) {
                        Text(week.commits, format: .number).font(.app(.figure)).foregroundStyle(theme.ink)
                            .contentTransition(.numericText(value: Double(week.commits)))
                        Text("commits").font(.app(.callout)).foregroundStyle(theme.secondaryInk)
                        Spacer(minLength: 8)
                        (week == last ? Text("This week") : Text("Week of \(week.start, format: .dateTime.month().day())"))
                            .font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                    WeekColumns(weeks: weeks, chosen: index) { at in
                        withAnimation(Moves.choice) { chosen = weeks[at].start }
                    }
                }
                .padding(Space.margin)
                .card()
            }
        }
    }
}

private struct WeekColumns: View {
    var weeks: [DevelopmentWeek]
    var chosen: Int
    var choose: (Int) -> Void
    private static let height: CGFloat = 84
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let most = Double(max(weeks.map(\.commits).max() ?? 1, 1))
        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array(weeks.enumerated()), id: \.element.start) { index, week in
                    RoundedRectangle(cornerRadius: 5, style: .continuous).fill(index == chosen ? theme.accent : theme.ink.opacity(0.13))
                        .frame(height: week.commits == 0 ? 3 : max(8, Self.height * Double(week.commits) / most))
                        .uncovers(from: .bottom, after: Double(index) * 0.03)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .contentShape(.rect)
                        .onTapGesture { choose(index) }
                        .accessibilityElement()
                        .accessibilityLabel(Text("Week of \(week.start, format: .dateTime.month().day())"))
                        .accessibilityValue(Text("\(week.commits) commits"))
                        .accessibilityAddTraits(.isButton)
                }
            }
            .frame(height: Self.height)
            .sensoryFeedback(.selection, trigger: chosen)
            HStack {
                if let first = weeks.first { Text(first.start, format: .dateTime.month().day()) }
                Spacer()
                Text("This week")
            }
            .font(.app(.caption)).foregroundStyle(theme.colors.tertiaryInk).accessibilityHidden(true)
        }
    }
}

/// The same in a few points, for a row.
struct PaceLine: View {
    var weeks: [DevelopmentWeek]
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let shown = weeks.suffix(8), most = Double(max(shown.map(\.commits).max() ?? 1, 1))
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(shown, id: \.start) { week in
                Capsule().fill(week.commits == 0 ? theme.ink.opacity(0.1) : week.start == shown.last?.start ? theme.accent : theme.ink.opacity(0.26))
                    .frame(width: 3, height: week.commits == 0 ? 3 : max(4, 20 * (Double(week.commits) / most).squareRoot()))
            }
        }
        .frame(height: 20, alignment: .bottom)
        .accessibilityHidden(true)
    }
}
