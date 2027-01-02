import CoreGraphics
import ImageIO
import MisotoFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Pictures as both systems have them.
enum Pixels {
    /// Upright, and decoded at once.
    /// - Parameter most: Pixels of its longer side.
    static func read(_ data: Data, most: Int? = nil) -> CGImage? {
        if let most { return ImageDownsampler.downsample(data: data, maxPixelSize: most) }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    static func jpeg(_ picture: CGImage, quality: Double = 0.85) -> Data? {
        // What can be seen through is white, as on paper.
        let size = CGSize(width: picture.width, height: picture.height)
        return draw(size, on: CGColor(gray: 1, alpha: 1)) { $0.draw(picture, in: CGRect(origin: .zero, size: size)) }.flatMap { write($0, .jpeg, quality) }
    }

    /// With what can be seen through.
    static func png(_ picture: CGImage) -> Data? { write(picture, .png, 1) }

    /// The middle of it as a square PNG, small enough to be read by every device in a moment.
    static func squareIcon(_ picture: CGImage) -> Data? {
        let side = 512.0, share = side / Double(max(min(picture.width, picture.height), 1))
        let whole = CGSize(width: Double(picture.width) * share, height: Double(picture.height) * share)
        return draw(CGSize(width: side, height: side)) {
            $0.draw(picture, in: CGRect(x: (side - whole.width) / 2, y: (side - whole.height) / 2, width: whole.width, height: whole.height))
        }.flatMap { write($0, .png, 1) }
    }

    static func draw(_ size: CGSize, on ground: CGColor? = nil, _ paint: (CGContext) -> Void) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        if let ground {
            context.setFillColor(ground)
            context.fill(CGRect(origin: .zero, size: size))
        }
        paint(context)
        return context.makeImage()
    }

    private static func write(_ picture: CGImage, _ type: UTType, _ quality: Double) -> Data? {
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, picture, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }
}

extension Image {
    init(_ picture: CGImage) { self.init(decorative: picture, scale: 1) }
}

/// A file that is about to be handed on.
struct SharedFile: Identifiable {
    var id = UUID()
    var url: URL
}
