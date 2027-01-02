// The outside of a device, put together from what Xcode draws around a simulator: shell <device type bundle> <out.png>
// Where its screen is, the picture is clear. Where that is, is said as JSON.

import CoreGraphics
import Foundation
import ImageIO

struct Failure: Error { var words: String }

struct Chrome: Decodable {
    struct Images: Decodable {
        struct Sizing: Decodable { var leftWidth, rightWidth, topHeight, bottomHeight: CGFloat }
        var topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left, composite: String?
        var sizing: Sizing
    }
    struct Input: Decodable {
        struct Offsets: Decodable { var normal: Point }
        struct Point: Decodable { var x, y: CGFloat }
        var image, anchor, align: String
        var onTop: Bool
        var offsets: Offsets
    }
    var images: Images
    var inputs: [Input]
}

/// The screen in the picture, as shares of it; `ratio` is how wide the picture is for each pixel of its height, and `round` how
/// round the screen is, as a share of its width.
struct Told: Encodable { var ratio, x, y, width, height, round: Double }

/// A page of drawing, whose size is what matters first.
struct Drawing {
    var page: CGPDFPage
    var size: CGSize { page.getBoxRect(.mediaBox).size }

    init?(_ url: URL) {
        guard let page = CGPDFDocument(url as CFURL)?.page(at: 1) else { return nil }
        self.page = page
    }

    /// In coordinates that begin at the top left.
    func draw(in place: CGRect, of context: CGContext) {
        context.saveGState()
        // Some have more on them than belongs to them.
        context.clip(to: [place])
        context.translateBy(x: place.minX, y: place.maxY)
        context.scaleBy(x: place.width / size.width, y: -place.height / size.height)
        context.drawPDFPage(page)
        context.restoreGState()
    }
}

func plist(_ url: URL) throws -> [String: Any] {
    guard let read = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any] else { throw Failure(words: "\(url.lastPathComponent) says nothing") }
    return read
}

func canvas(_ size: CGSize, _ scale: CGFloat) throws -> CGContext {
    guard
        let context = CGContext(
            data: nil, width: Int((size.width * scale).rounded(.up)), height: Int((size.height * scale).rounded(.up)), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw Failure(words: "there is no room to draw in") }
    context.interpolationQuality = .high
    context.translateBy(x: 0, y: CGFloat(context.height))
    context.scaleBy(x: scale, y: -scale)
    return context
}

/// The pixels of a canvas, from the top left.
struct Pixels {
    var context: CGContext
    func at(_ x: Int, _ y: Int) -> (red: UInt8, alpha: UInt8) {
        let pixel = context.data!.assumingMemoryBound(to: UInt8.self) + y * context.bytesPerRow + x * 4
        return (max(pixel[0], pixel[1], pixel[2]), pixel[3])
    }
}

/// How far the black in the middle of a drawing goes, which is the glass with its rim. Nil where there is none: some are empty.
func glass(of drawing: Drawing) throws -> CGRect? {
    let context = try canvas(drawing.size, 1)
    drawing.draw(in: CGRect(origin: .zero, size: drawing.size), of: context)
    let pixels = Pixels(context: context), middle = (x: context.width / 2, y: context.height / 2)
    guard pixels.at(middle.x, middle.y).alpha > 250 else { return nil }
    func run(_ limit: Int, _ from: Int, _ step: Int, _ at: (Int) -> (red: UInt8, alpha: UInt8)) -> Int {
        var here = from
        while (0..<limit).contains(here + step), at(here + step).red < 6, at(here + step).alpha > 250 { here += step }
        return here
    }
    let left = run(context.width, middle.x, -1) { pixels.at($0, middle.y) }, right = run(context.width, middle.x, 1) { pixels.at($0, middle.y) }
    let top = run(context.height, middle.y, -1) { pixels.at(middle.x, $0) }, bottom = run(context.height, middle.y, 1) { pixels.at(middle.x, $0) }
    return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
}

func shell(of type: URL, longest: CGFloat = 1200) throws -> (picture: CGImage, told: Told) {
    let about = type.appending(path: "Contents/Resources")
    let profile = try plist(about.appending(path: "profile.plist"))
    let able = try plist(about.appending(path: "capabilities.plist"))["capabilities"] as? [String: Any]
    guard let name = (profile["chromeIdentifier"] as? String)?.split(separator: ".").last, let sizes = able?["ScreenDimensionsCapability"] as? [String: Any],
        let wide = sizes["main-screen-width"] as? CGFloat, let high = sizes["main-screen-height"] as? CGFloat, let dense = sizes["main-screen-scale"] as? CGFloat
    else { throw Failure(words: "nothing is drawn around this kind") }
    let parts = URL(filePath: "/Library/Developer/DeviceKit/Chrome/\(name).devicechrome/Contents/Resources")
    let chrome = try JSONDecoder().decode(Chrome.self, from: Data(contentsOf: parts.appending(path: "chrome.json"))), images = chrome.images, sizing = images.sizing
    func part(_ name: String?) -> Drawing? { name.flatMap { Drawing(parts.appending(path: "\($0).pdf")) } }

    let screen = CGSize(width: wide / dense, height: high / dense)
    let sum = CGSize(width: screen.width + sizing.leftWidth + sizing.rightWidth, height: screen.height + sizing.topHeight + sizing.bottomHeight)
    // Two phones of different sizes may share their parts, and the whole is that of one of them. That of a watch may be
    // drawn in pixels, and its crown makes it wider.
    let isWatch = name.hasPrefix("watch"), drawing = part(images.composite)
    let share = drawing.map { abs($0.size.height - sum.height) > abs($0.size.height / dense - sum.height) } == true ? 1 / dense : 1
    let drawn = drawing.flatMap { isWatch || max(abs($0.size.width - sum.width), abs($0.size.height - sum.height)) < 10 ? $0 : nil }
    let black = try drawn.flatMap { try glass(of: $0) }, whole = black == nil ? nil : drawn
    let size = whole.map { CGSize(width: $0.size.width * share, height: $0.size.height * share) } ?? sum
    // Buttons stand out.
    let room: CGFloat = 24, body = CGRect(origin: CGPoint(x: room, y: room), size: size), zoom = longest / (max(size.width, size.height) + 2 * room)
    let context = try canvas(body.insetBy(dx: -room, dy: -room).size, zoom)

    func buttons(onTop: Bool) {
        for input in chrome.inputs where input.onTop == onTop {
            guard let drawing = part(input.image) else { continue }
            let its = drawing.size, offset = input.offsets.normal
            func along(_ start: CGFloat, _ end: CGFloat, _ length: CGFloat, _ offset: CGFloat) -> CGFloat {
                switch input.align {
                case "center": (start + end - length) / 2 + offset
                case "trailing": end - length + offset
                default: start + offset
                }
            }
            let origin: CGPoint =
                switch input.anchor {
                case "left": CGPoint(x: body.minX - its.width + offset.x, y: along(body.minY, body.maxY, its.height, offset.y))
                case "right": CGPoint(x: body.maxX + offset.x, y: along(body.minY, body.maxY, its.height, offset.y))
                case "top": CGPoint(x: along(body.minX, body.maxX, its.width, offset.x), y: body.minY - its.height + offset.y)
                default: CGPoint(x: along(body.minX, body.maxX, its.width, offset.x), y: body.maxY + offset.y)
                }
            drawing.draw(in: CGRect(origin: origin, size: its), of: context)
        }
    }

    buttons(onTop: false)
    var place = CGRect(origin: CGPoint(x: body.minX + sizing.leftWidth, y: body.minY + sizing.topHeight), size: screen)
    if let whole, let black {
        whole.draw(in: body, of: context)
        place.origin = CGPoint(x: body.minX + black.midX * share - screen.width / 2, y: body.minY + black.midY * share - screen.height / 2)
    } else {
        guard let topLeft = part(images.topLeft), let topRight = part(images.topRight), let bottomLeft = part(images.bottomLeft), let bottomRight = part(images.bottomRight) else { throw Failure(words: "its corners are missing") }
        let (a, b, c, d) = (topLeft.size, topRight.size, bottomLeft.size, bottomRight.size)
        // The edges reach under the corners a little, so that no light comes through between them.
        part(images.top)?.draw(in: CGRect(x: body.minX + a.width - 0.5, y: body.minY, width: size.width - a.width - b.width + 1, height: a.height), of: context)
        part(images.bottom)?.draw(in: CGRect(x: body.minX + c.width - 0.5, y: body.maxY - c.height, width: size.width - c.width - d.width + 1, height: c.height), of: context)
        part(images.left)?.draw(in: CGRect(x: body.minX, y: body.minY + a.height - 0.5, width: a.width, height: size.height - a.height - c.height + 1), of: context)
        part(images.right)?.draw(in: CGRect(x: body.maxX - b.width, y: body.minY + b.height - 0.5, width: b.width, height: size.height - b.height - d.height + 1), of: context)
        topLeft.draw(in: CGRect(origin: body.origin, size: a), of: context)
        topRight.draw(in: CGRect(origin: CGPoint(x: body.maxX - b.width, y: body.minY), size: b), of: context)
        bottomLeft.draw(in: CGRect(origin: CGPoint(x: body.minX, y: body.maxY - c.height), size: c), of: context)
        bottomRight.draw(in: CGRect(origin: CGPoint(x: body.maxX - d.width, y: body.maxY - d.height), size: d), of: context)
    }

    // The screen is cut out, as round as it is.
    let mask = (profile["framebufferMask"] as? String).flatMap { Drawing(about.appending(path: "\($0).pdf")) }
    context.saveGState()
    context.setBlendMode(.destinationOut)
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    context.setBlendMode(.normal)
    if let mask { mask.draw(in: place, of: context) } else { context.fill([place]) }
    context.endTransparencyLayer()
    context.restoreGState()
    if let bar = (profile["sensorBarImage"] as? String).flatMap({ Drawing(about.appending(path: "\($0).pdf")) }) {
        bar.draw(in: CGRect(x: place.midX - bar.size.width / 2, y: place.minY, width: bar.size.width, height: bar.size.height), of: context)
        // Where the cameras float in the screen that drawing is empty, and no picture of the screen shows them either.
        if ["sensor_bar_class_04", "sensor_bar_class_05"].contains(profile["sensorBarImage"] as? String), screen.width < screen.height / 2 {
            let island = CGRect(x: place.midX - 62.5, y: place.minY + ([393, 430].contains(screen.width) ? 11 : 14), width: 125, height: 37)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.addPath(CGPath(roundedRect: island, cornerWidth: island.height / 2, cornerHeight: island.height / 2, transform: nil))
            context.fillPath()
        }
    }
    buttons(onTop: true)

    // Without the room that no button needed.
    let pixels = Pixels(context: context), across = 0..<context.width, down = 0..<context.height
    func isBare(column x: Int) -> Bool { !down.contains { pixels.at(x, $0).alpha > 8 } }
    func isBare(row y: Int) -> Bool { !across.contains { pixels.at($0, y).alpha > 8 } }
    guard let left = across.first(where: { !isBare(column: $0) }), let right = across.last(where: { !isBare(column: $0) }), let top = down.first(where: { !isBare(row: $0) }), let bottom = down.last(where: { !isBare(row: $0) })
    else { throw Failure(words: "nothing was drawn") }
    let kept = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    guard let picture = context.makeImage()?.cropping(to: kept) else { throw Failure(words: "no picture came of it") }

    // How round: how long the first row of the mask is shorter than the screen.
    var round = 0.0
    if let mask {
        let small = try canvas(CGSize(width: 400, height: 400 * screen.height / screen.width), 1)
        mask.draw(in: CGRect(x: 0, y: 0, width: 400, height: 400 * screen.height / screen.width), of: small)
        let look = Pixels(context: small)
        round = Double((0..<200).first { look.at($0, 1).alpha > 128 } ?? 0) / 400
    }
    let told = Told(
        ratio: kept.width / kept.height, x: (place.minX * zoom - kept.minX) / kept.width, y: (place.minY * zoom - kept.minY) / kept.height, width: place.width * zoom / kept.width, height: place.height * zoom / kept.height, round: round)
    return (picture, told)
}

guard CommandLine.arguments.count == 3 else {
    print("shell <device type bundle> <out.png>")
    exit(2)
}
do {
    let made = try shell(of: URL(filePath: CommandLine.arguments[1]))
    guard let file = CGImageDestinationCreateWithURL(URL(filePath: CommandLine.arguments[2]) as CFURL, "public.png" as CFString, 1, nil) else { throw Failure(words: "it cannot be written there") }
    CGImageDestinationAddImage(file, made.picture, nil)
    guard CGImageDestinationFinalize(file) else { throw Failure(words: "it could not be written") }
    print(String(decoding: try JSONEncoder().encode(made.told), as: UTF8.self))
} catch {
    print((error as? Failure)?.words ?? "\(error)")
    exit(1)
}
