import XCTest

/// Not a test: it stays, and carries out what the service asks for until it is stopped.
final class Hands: XCTestCase {
    @MainActor
    func testServe() async throws {
        continueAfterFailure = true
        executionTimeAllowance = .greatestFiniteMagnitude
        let given = ProcessInfo.processInfo.environment
        let door = try Door(port: XCTUnwrap(UInt16(given["HANDS_PORT"] ?? "")), key: XCTUnwrap(given["HANDS_KEY"]))
        for await request in door.requests {
            await request.answer(Self.perform(request.wish))
        }
    }

    @MainActor
    private static func perform(_ wish: Wish) async -> Data {
        switch wish.act {
        case "look": return look(width: wish.width ?? 600)
        case "type": await Touch.type(wish.text ?? "")
        default: await move(wish)
        }
        return Data()
    }

    @MainActor
    private static func look(width: Double) -> Data {
        let image = XCUIScreen.main.screenshot().image
        let size = CGSize(width: width, height: (width * image.size.height / max(image.size.width, 1)).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format)
            .jpegData(withCompressionQuality: 0.6) { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    #if os(tvOS)
    @MainActor
    private static func move(_ wish: Wish) async {
        let buttons: [String: XCUIRemote.Button] = [
            "up": .up, "down": .down, "left": .left, "right": .right, "select": .select, "menu": .menu, "play": .playPause, "home": .home,
        ]
        if let button = buttons[wish.act] { XCUIRemote.shared.press(button) }
    }
    #else
    @MainActor
    private static func move(_ wish: Wish) async {
        let device = XCUIDevice.shared
        switch wish.act {
        case "home": device.press(.home)
        case "turn": device.orientation = device.orientation.isLandscape ? .portrait : .landscapeLeft
        case "touch":
            guard let path = wish.path, !path.isEmpty, path.allSatisfy({ $0.count == 3 }) else { return }
            let size = XCUIScreen.main.screenshot().image.size
            let steps = path.map { [NSNumber(value: $0[0] * size.width), NSNumber(value: $0[1] * size.height), NSNumber(value: $0[2])] }
            // A device turned to its left shows its interface turned to the right.
            let orientation: UIInterfaceOrientation = switch device.orientation {
            case .landscapeLeft: .landscapeRight
            case .landscapeRight: .landscapeLeft
            default: .portrait
            }
            await Touch.move(along: steps, orientation: orientation.rawValue)
        default: break
        }
    }
    #endif
}

/// What is asked for, in one line of JSON.
struct Wish: Decodable, Sendable {
    var key: String
    var act: String
    /// Of the picture, in pixels.
    var width: Double?
    /// Where the finger is: shares of the screen from its top left corner, and the second.
    var path: [[Double]]?
    var text: String?
}
