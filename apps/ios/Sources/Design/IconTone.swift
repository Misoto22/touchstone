import CoreGraphics
import SwiftUI

/// The colour an icon is remembered by: that of its colourful parts, and none for one in black and white.
struct IconTone: Hashable, Sendable {
    var red, green, blue: Double

    var colour: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    init?(_ icon: CGImage) {
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { room in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(data: room.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(icon, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard isDrawn else { return nil }
        // The colours of twelve parts of the wheel apart, as orange and blue together are only mud.
        var parts = [(weight: Double, red: Double, green: Double, blue: Double)](repeating: (0, 0, 0, 0), count: 12)
        for start in stride(from: 0, to: pixels.count, by: 4) {
            let (r, g, b) = (Double(pixels[start]) / 255, Double(pixels[start + 1]) / 255, Double(pixels[start + 2]) / 255)
            let high = max(r, g, b), span = high - min(r, g, b)
            guard span > 0.12 else { continue }
            let turn = high == r ? ((g - b) / span + 6).truncatingRemainder(dividingBy: 6) : high == g ? (b - r) / span + 2 : (r - g) / span + 4
            let part = Int(turn * 2) % 12
            parts[part] = (parts[part].weight + span, parts[part].red + r * span, parts[part].green + g * span, parts[part].blue + b * span)
        }
        guard let most = parts.max(by: { $0.weight < $1.weight }), most.weight > Double(side * side) * 0.02 else { return nil }
        (red, green, blue) = (most.red / most.weight, most.green / most.weight, most.blue / most.weight)
    }
}
