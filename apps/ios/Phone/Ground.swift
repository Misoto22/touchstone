import MisotoTheme
import SwiftUI

/// What lies behind a page: paper with a breath of colour at its head, which is gone before the
/// reading begins. A page about one thing takes the colour of that thing.
struct Backdrop: View {
    @Environment(\.misotoTheme) private var theme
    @Environment(\.backdrop) private var colour
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var strength: Double { contrast == .increased ? 0 : scheme == .dark ? 0.26 : 0.17 }

    var body: some View {
        theme.paper
            .overlay(alignment: .top) {
                let one = colour ?? theme.accent, paper = theme.paper
                let glow = Hue.amber.tint.ink
                MeshGradient(
                    width: 3, height: 3, points: [[0, 0], [0.5, 0], [1, 0], [0, 0.45], [0.58, 0.38], [1, 0.52], [0, 1], [0.5, 1], [1, 1]],
                    colors: [
                        paper.mix(with: one, by: strength * 0.9), paper.mix(with: one, by: strength * 0.45), paper.mix(with: glow, by: strength * 0.7), paper.mix(with: one, by: strength * 0.35),
                        paper.mix(with: one, by: strength * 0.2), paper.mix(with: glow, by: strength * 0.25), paper, paper, paper,
                    ]
                )
                .frame(height: 420)
                Contours().stroke(one.opacity(contrast == .increased ? 0 : scheme == .dark ? 0.16 : 0.11), lineWidth: 0.8)
                    .frame(height: 420)
                    .mask { LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.8)) }
            }
            .ignoresSafeArea()
    }
}

/// The lines of a map, around a hill beyond the corner.
private struct Contours: Shape {
    func path(in page: CGRect) -> Path {
        var path = Path()
        let top = CGPoint(x: page.minX + page.width * 0.86, y: page.minY + 40)
        for ring in 1...11 {
            let radius = CGFloat(ring) * 34 + 8
            for step in 0...72 {
                let angle = CGFloat(step) / 72 * 2 * .pi
                // Both waves end where they began, so the line closes.
                let bend = 1 + 0.09 * sin(angle * 3 + CGFloat(ring) * 0.22) + 0.05 * cos(angle * 2 - CGFloat(ring) * 0.35)
                let point = CGPoint(x: top.x + cos(angle) * radius * bend * 1.15, y: top.y + sin(angle) * radius * bend)
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }
        return path
    }
}
