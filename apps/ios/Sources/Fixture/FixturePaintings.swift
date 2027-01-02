#if DEBUG
import CoreGraphics
import Foundation

/// Pictures that nobody made: a sky, a sun and hills, in colours and lines of their own for each number.
enum FixturePaintings {
    /// `/v1/pictures/{studio}/{work}/{number}`, and `/look` for one that is being made.
    static func answer(_ path: String, _ all: [String: Any], isSmall: Bool) -> Data? {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count == 5, parts[1] == "pictures", parts[4] == "look" || Int(parts[4]) != nil else { return nil }
        let works = ((all["/v1/gallery"] as? [String: Any])?["works"] as? [[String: Any]] ?? []) + ((all["/v1/pictures"] as? [String: Any])?["studios"] as? [[String: Any]] ?? []).flatMap { $0["works"] as? [[String: Any]] ?? [] }
        // Those of `-many` are the same ones again.
        let id = parts[3].split(separator: "x").first.map(String.init) ?? parts[3], seed = parts[3].unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        let work = works.first { $0["id"] as? String == id }
        var size = CGSize(width: work?["width"] as? Int ?? 1216, height: work?["height"] as? Int ?? 832)
        if isSmall { size = CGSize(width: size.width * 512 / max(size.width, size.height), height: size.height * 512 / max(size.width, size.height)) }
        return Pixels.draw(size) { paint(seed + (Int(parts[4]) ?? 0) * 77, size, $0) }.flatMap { Pixels.jpeg($0) }
    }

    /// `-many`: five hundred of them, over months.
    static func many(_ gallery: [String: Any]) -> [String: Any] {
        guard let works = gallery["works"] as? [[String: Any]], !works.isEmpty else { return gallery }
        let all = (0..<500).map { at -> [String: Any] in
            let work = works[at % works.count], begun = at * 9_000 + 60
            return work.merging(["id": "\(work["id"] ?? "")x\(at)", "at": "@-\(begun + 24)", "finished": "@-\(begun)"]) { $1 }
        }
        return gallery.merging(["works": all]) { $1 }
    }

    private static func paint(_ seed: Int, _ size: CGSize, _ page: CGContext) {
        var state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 | 1
        func chance() -> CGFloat {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return CGFloat(state % 10_000) / 10_000
        }
        let skies: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(0.08, 0.55, 0.62, 0.35), (0.03, 0.5, 0.75, 0.3), (0.55, 0.3, 0.6, 0.45), (0.12, 0.4, 0.5, 0.25), (0.9, 0.3, 0.66, 0.4), (0.48, 0.3, 0.1, 0.35)]
        let sky = skies[Int(chance() * CGFloat(skies.count)) % skies.count]
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        if let light = CGGradient(colorsSpace: space, colors: [colour(sky.0, sky.1, 0.97), colour(sky.2, sky.3, 0.72)] as CFArray, locations: [0, 1]) {
            page.drawLinearGradient(light, start: CGPoint(x: 0, y: size.height * 0.3), end: CGPoint(x: 0, y: size.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        let sun = CGPoint(x: size.width * (0.2 + 0.6 * chance()), y: size.height * (0.48 + 0.3 * chance())), round = min(size.width, size.height) * (0.05 + 0.07 * chance())
        page.setFillColor(colour(sky.0, 0.12, 1))
        page.fillEllipse(in: CGRect(x: sun.x - round, y: sun.y - round, width: round * 2, height: round * 2))
        for hill in 0..<4 {
            let base = size.height * (0.5 - 0.13 * CGFloat(hill)), swing = size.height * (0.05 + 0.05 * chance()), wave = 1.2 + 2.6 * chance(), shift = 6 * chance(), line = CGMutablePath()
            line.move(to: .zero)
            for step in 0...60 {
                let x = CGFloat(step) / 60
                line.addLine(to: CGPoint(x: x * size.width, y: base + swing * (sin(x * wave * 3 + shift) + 0.4 * sin(x * wave * 8 + shift * 2))))
            }
            line.addLine(to: CGPoint(x: size.width, y: 0))
            line.closeSubpath()
            page.addPath(line)
            page.setFillColor(colour(sky.2, sky.3 + 0.08 * CGFloat(hill), 0.62 - 0.14 * CGFloat(hill)))
            page.fillPath()
        }
    }

    private static func colour(_ hue: CGFloat, _ depth: CGFloat, _ light: CGFloat) -> CGColor {
        func part(_ shift: CGFloat) -> CGFloat {
            let at = (shift + hue * 6).truncatingRemainder(dividingBy: 6)
            return light - light * depth * max(0, min(at, 4 - at, 1))
        }
        return CGColor(srgbRed: part(5), green: part(3), blue: part(1), alpha: 1)
    }
}
#endif
