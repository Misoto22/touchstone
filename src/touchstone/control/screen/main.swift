import AppKit
import IOKit.pwr_mgt
import Network
import ScreenCaptureKit
import VideoToolbox

// Shows the screen of this Mac to the service as a film, and moves the pointer and the keys for it. It is an app of its own, so that
// macOS asks the owner for it by name, and not for the terminal or the Python that began it. It answers on this Mac only, to who
// knows the key, and ends by itself once nobody has looked for a while.
//
// Whoever connects sends lines of JSON, the first with the key. Back come pieces: four bytes for how long one is, one for what it
// is, and then that. `s` is how the screen is, `-` why something was not done, `p` what a player needs to know before the film, and
// `k` or `f` a picture of it, which begins with its number: a whole one, or what changed since the one before.

struct Wish: Decodable {
    var key: String?
    var act: String
    var screen: UInt32?
    var width: Int?
    /// The picture that was seen last.
    var number: UInt32?
    /// Shares of the screen from its top left corner.
    var at: [Double]?
    var count: Int?
    var side: String?
    /// How far to scroll, as shares of the screen.
    var by: [Double]?
    /// `began`, `changed` or `ended`, as a finger does it. Without one it is a turn of the wheel.
    var phase: String?
    /// How fast the finger left, in screens a second.
    var speed: [Double]?
    var text: String?
    var button: String?
    var with: [String]?
    var app: String?
}

struct Screen: Encodable { var id: UInt32, name: String, width: Int, height: Int }
struct State: Encodable { var sees: Bool, touches: Bool, isLocked: Bool, front: String, screens: [Screen] }

enum Refusal: String, Error { case sees, touches, locked, unknown, film }

@MainActor
enum Screens {
    static var all: [Screen] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return nil }
            return Screen(id: id, name: screen.localizedName, width: Int(screen.frame.width), height: Int(screen.frame.height))
        }
    }

    static var isLocked: Bool { (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false }

    static func frame(_ id: UInt32?) -> CGRect { CGDisplayBounds(id ?? CGMainDisplayID()) }
}

@MainActor
enum Input {
    private static let source = CGEventSource(stateID: .hidSystemState)
    private static let keys: [String: CGKeyCode] = [
        "return": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53, "left": 123, "right": 124, "down": 125, "up": 126,
        "forward_delete": 117, "home": 115, "end": 119, "page_up": 116, "page_down": 121,
        "a": 0, "b": 11, "c": 8, "d": 2, "e": 14, "f": 3, "g": 5, "h": 4, "i": 34, "j": 38, "k": 40, "l": 37, "m": 46, "n": 45, "o": 31, "p": 35, "q": 12, "r": 15,
        "s": 1, "t": 17, "u": 32, "v": 9, "w": 13, "x": 7, "y": 16, "z": 6, "0": 29, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25,
        "=": 24, "-": 27, "[": 33, "]": 30, ";": 41, "'": 39, ",": 43, ".": 47, "/": 44, "\\": 42, "`": 50,
    ]
    private static let flags: [String: CGEventFlags] = ["command": .maskCommand, "control": .maskControl, "option": .maskAlternate, "shift": .maskShift]

    /// Where the button went down, so that it is never left down.
    private static var held: CGPoint?
    private static var presses = 1

    static func click(_ at: CGPoint, side: String, count: Int) async {
        glide?.cancel()
        let isRight = side == "right", button: CGMouseButton = isRight ? .right : .left
        mouse(.mouseMoved, at, button, 0)
        try? await Task.sleep(for: .milliseconds(10))
        for press in 1...min(max(count, 1), 3) {
            mouse(isRight ? .rightMouseDown : .leftMouseDown, at, button, press)
            try? await Task.sleep(for: .milliseconds(20))
            mouse(isRight ? .rightMouseUp : .leftMouseUp, at, button, press)
        }
    }

    /// - Parameter count: The second press of two is another one than the first again: it takes whole words.
    static func take(_ at: CGPoint, count: Int) {
        glide?.cancel()
        presses = min(max(count, 1), 3)
        mouse(.mouseMoved, at, .left, 0)
        mouse(.leftMouseDown, at, .left, presses)
        held = at
    }

    /// Moves the pointer, and what it holds.
    static func move(_ at: CGPoint) {
        guard held != nil else { return mouse(.mouseMoved, at, .left, 0) }
        mouse(.leftMouseDragged, at, .left, presses)
        held = at
    }

    static func letGo(_ at: CGPoint? = nil) {
        guard let last = held else { return }
        mouse(.leftMouseUp, at ?? last, .left, presses)
        held = nil
    }

    private static func mouse(_ type: CGEventType, _ at: CGPoint, _ button: CGMouseButton, _ count: Int) {
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: at, mouseButton: button)
        event?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
        event?.post(tap: .cghidEventTap)
    }

    /// What goes on by itself after a finger has left, as it does on a trackpad.
    private static var glide: Task<Void, Never>?
    /// Parts of a point that were not scrolled yet.
    private static var owed = CGVector.zero

    static func scroll(_ by: [Double], _ phase: String?, speed: [Double]?, at place: CGPoint, in frame: CGRect) {
        guard by.count == 2 else { return }
        func far(_ share: Double, _ length: CGFloat) -> Double { min(max(share, -2), 2) * length }
        let way = CGVector(dx: far(by[0], frame.width), dy: far(by[1], frame.height))
        // The pointer stays where the finger came down, so that the same thing is scrolled all the way.
        if phase != "changed", phase != "ended" {
            glide?.cancel()
            owed = .zero
            mouse(.mouseMoved, place, .left, 0)
        }
        switch phase {
        case "began": wheel(way, .began)
        case "changed": wheel(way, .changed)
        case "ended":
            wheel(way, .ended)
            guard let speed, speed.count == 2 else { return }
            let pace = CGVector(dx: min(max(speed[0], -12), 12) * frame.width, dy: min(max(speed[1], -12), 12) * frame.height)
            if hypot(pace.dx, pace.dy) > 80 { glide = Task { await roll(pace) } }
        default: wheel(way)
        }
    }

    private static func roll(_ begun: CGVector) async {
        var pace = begun, momentum = CGMomentumScrollPhase.begin, last = ContinuousClock.now
        while hypot(pace.dx, pace.dy) > 12, (try? await Task.sleep(for: .milliseconds(12))) != nil {
            let now = ContinuousClock.now, passed = Double((now - last).components.attoseconds) / 1e18
            last = now
            wheel(CGVector(dx: pace.dx * passed, dy: pace.dy * passed), momentum: momentum)
            momentum = .continuous
            // As much slower in every millisecond as a list on a phone.
            let left = pow(0.998, passed * 1000)
            pace = CGVector(dx: pace.dx * left, dy: pace.dy * left)
        }
        wheel(.zero, momentum: .end)
    }

    private static func wheel(_ way: CGVector, _ phase: CGScrollPhase? = nil, momentum: CGMomentumScrollPhase = .none) {
        let whole = CGVector(dx: (owed.dx + way.dx).rounded(.towardZero), dy: (owed.dy + way.dy).rounded(.towardZero))
        owed = CGVector(dx: owed.dx + way.dx - whole.dx, dy: owed.dy + way.dy - whole.dy)
        let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: Int32(whole.dy), wheel2: Int32(whole.dx), wheel3: 0)
        if let phase { event?.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue)) }
        if momentum != .none { event?.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(momentum.rawValue)) }
        event?.post(tap: .cghidEventTap)
    }

    static func type(_ text: String) async {
        for letter in text {
            if letter.isNewline { _ = press("return", []); continue }
            let units = Array(String(letter).utf16)
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: isDown)
                event?.flags = []
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event?.post(tap: .cghidEventTap)
            }
            try? await Task.sleep(for: .milliseconds(6))
        }
    }

    static func press(_ name: String, _ with: [String]) -> Bool {
        guard let key = keys[name] else { return false }
        let held = with.compactMap { flags[$0] }.reduce(into: CGEventFlags()) { $0.insert($1) }
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown)
            event?.flags = held
            event?.post(tap: .cghidEventTap)
        }
        return true
    }
}

/// The screen as a film in H.264, made so that a picture never waits for the next one.
final class Film: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    // Everything here is touched on this queue only.
    private let queue = DispatchQueue(label: "film")
    private let give: @Sendable (Data) -> Void
    private let lost: @Sendable () -> Void
    private var stream: SCStream?
    private var session: VTCompressionSession?
    private var number: UInt32 = 0
    private var seen: UInt32 = 0
    private var last: CVPixelBuffer?
    private var needsWhole = true
    /// Looks at a screen that has come to rest, which make it sharp.
    private var rest: DispatchSourceTimer?
    private var resting = 0
    /// Something changed while the other side was still behind.
    private var owes = false
    /// Pictures on their way at most. More of them would only be late.
    private static let ahead: UInt32 = 5
    private static let rate: Int32 = 60

    init(give: @escaping @Sendable (Data) -> Void, lost: @escaping @Sendable () -> Void) { (self.give, self.lost) = (give, lost) }

    func begin(_ id: UInt32?, width: Int) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let wanted = id ?? CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == wanted }) ?? content.displays.first else { throw Refusal.unknown }
        let mode = CGDisplayCopyDisplayMode(display.displayID)
        let most = min(mode?.pixelWidth ?? display.width, 3840)
        // Only even sizes can be made into a film.
        let wide = min(max(width, 320), most) / 2 * 2, high = wide * display.height / max(display.width, 1) / 2 * 2
        let settings = SCStreamConfiguration()
        (settings.width, settings.height, settings.showsCursor, settings.queueDepth) = (wide, high, true, 4)
        settings.minimumFrameInterval = CMTime(value: 1, timescale: Self.rate)
        settings.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

        var made: VTCompressionSession?
        let wish = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true] as CFDictionary
        VTCompressionSessionCreate(allocator: nil, width: Int32(wide), height: Int32(high), codecType: kCMVideoCodecType_H264, encoderSpecification: wish, imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &made)
        guard let made else { throw Refusal.film }
        let bits = min(max(wide * high * 5, 2_000_000), 24_000_000)
        for (key, value) in [
            (kVTCompressionPropertyKey_RealTime, kCFBooleanTrue as CFTypeRef), (kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse),
            (kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_High_AutoLevel), (kVTCompressionPropertyKey_AverageBitRate, bits as CFNumber),
            (kVTCompressionPropertyKey_ExpectedFrameRate, Self.rate as CFNumber), (kVTCompressionPropertyKey_MaxKeyFrameInterval, 3600 as CFNumber),
        ] { VTSessionSetProperty(made, key: key, value: value) }
        queue.sync { session = made }

        let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: settings, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        queue.sync { self.stream = stream }
    }

    func end() {
        let stream = queue.sync {
            rest?.cancel()
            if let session { VTCompressionSessionInvalidate(session) }
            (rest, session, last) = (nil, nil, nil)
            defer { self.stream = nil }
            return self.stream
        }
        if let stream { Task { try? await stream.stopCapture() } }
    }

    func saw(_ number: UInt32) {
        queue.async {
            self.seen = max(self.seen, min(number, self.number))
            if self.owes { self.make() }
        }
    }

    private func missed(_ number: UInt32) {
        queue.async { (self.seen, self.needsWhole) = (max(self.seen, number), true) }
    }

    func stream(_: SCStream, didStopWithError _: any Error) { lost() }

    func stream(_: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of _: SCStreamOutputType) {
        // One without a picture says that nothing has changed.
        guard let picture = sample.imageBuffer else { return }
        (last, resting) = (picture, 0)
        make()
        if rest == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 0.2, repeating: 0.2)
            timer.setEventHandler { [weak self] in
                guard let self, resting < 4 else { return }
                resting += 1
                if resting > 1 { make() }
            }
            timer.resume()
            rest = timer
        }
    }

    private func make() {
        guard let session, let last else { return }
        owes = number - seen >= Self.ahead
        guard !owes else { return }
        number += 1
        let now = number, isWhole = needsWhole
        needsWhole = false
        let wish = isWhole ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        let status = VTCompressionSessionEncodeFrame(session, imageBuffer: last, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), duration: .invalid, frameProperties: wish, infoFlagsOut: nil) { [give, weak self] status, _, sample in
            guard status == noErr, let sample, let data = sample.dataBuffer, let bytes = try? data.dataBytes() else {
                // It is not on its way, and the next has to stand by itself.
                self?.missed(now)
                return
            }
            let kept = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]])?.first
            let isKey = kept?[kCMSampleAttachmentKey_NotSync] as? Bool != true
            if isKey, let format = sample.formatDescription {
                let sets = format.parameterSets.filter { $0.count < 1 << 16 }
                give(Data("p".utf8) + [UInt8(sets.count)] + sets.reduce(into: Data()) { $0 += withUnsafeBytes(of: UInt16($1.count).bigEndian) { Data($0) } + $1 })
            }
            give(Data((isKey ? "k" : "f").utf8) + withUnsafeBytes(of: now.bigEndian) { Data($0) } + bytes)
        }
        if status != noErr { (seen, needsWhole) = (now, true) }
    }
}

/// Somebody who looks.
@MainActor
final class Visit {
    private let connection: NWConnection
    private let key: String
    private let used: () -> Void
    private var isKnown = false
    private var film: Film?
    private var screen: UInt32?
    private var news: Task<Void, Never>?
    private var told: Data?
    private var doing: Task<Void, Never>?
    private var awake = IOPMAssertionID(0)

    init(_ connection: NWConnection, key: String, used: @escaping () -> Void) { (self.connection, self.key, self.used) = (connection, key, used) }

    func begin() {
        connection.stateUpdateHandler = { state in MainActor.assumeIsolated { if case .failed = state { self.end() } } }
        connection.start(queue: .main)
        Task {
            var rest = Data()
            while let (data, isOver) = await receive() {
                rest += data
                while let stop = rest.firstIndex(of: 10) {
                    let line = rest[rest.startIndex..<stop]
                    rest = Data(rest[(stop + 1)...])
                    guard take(Data(line)) else { return end() }
                }
                if isOver || rest.count > 1 << 20 { break }
            }
            end()
        }
    }

    private func receive() async -> (Data, Bool)? {
        await withCheckedContinuation { go in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, isOver, problem in
                go.resume(returning: problem == nil && (data != nil || isOver) ? (data ?? Data(), isOver) : nil)
            }
        }
    }

    private func end() {
        news?.cancel()
        film?.end()
        film = nil
        Input.letGo()
        if awake != 0 { IOPMAssertionRelease(awake); awake = 0 }
        connection.cancel()
    }

    /// Gives whether to go on.
    private func take(_ line: Data) -> Bool {
        guard let wish = try? JSONDecoder().decode(Wish.self, from: line), isKnown || wish.key == key else { return false }
        used()
        if !isKnown {
            isKnown = true
            news = Task {
                while !Task.isCancelled {
                    tellState()
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
        if wish.act == "seen" { film?.saw(wish.number ?? 0) } else {
            // One after the other, and what was seen does not wait for them.
            let before = doing
            doing = Task {
                await before?.value
                do { try await carryOut(wish) } catch { give(Data("-\((error as? Refusal)?.rawValue ?? "unknown")".utf8)) }
            }
        }
        return true
    }

    private func give(_ piece: Data) { Self.give(piece, connection) }

    nonisolated private static func give(_ piece: Data, _ connection: NWConnection) {
        connection.send(content: withUnsafeBytes(of: UInt32(piece.count).bigEndian) { Data($0) } + piece, completion: .idempotent)
    }

    private func tellState() {
        let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        let state = State(sees: CGPreflightScreenCaptureAccess(), touches: AXIsProcessTrusted(), isLocked: Screens.isLocked, front: front, screens: Screens.all)
        let coder = JSONEncoder()
        coder.outputFormatting = .sortedKeys
        guard let now = try? coder.encode(state), now != told else { return }
        told = now
        give(Data("s".utf8) + now)
    }

    private func watch(_ wish: Wish) async throws {
        film?.end()
        film = nil
        guard CGPreflightScreenCaptureAccess() else { throw Refusal.sees }
        // A screen that sleeps shows nothing.
        IOPMAssertionDeclareUserActivity("Touchstone shows this screen" as CFString, kIOPMUserActiveRemote, &awake)
        screen = wish.screen
        let film = Film { [connection] in Self.give($0, connection) } lost: { Task { @MainActor in self.give(Data("-film".utf8)) } }
        do { try await film.begin(wish.screen, width: wish.width ?? 1600) } catch {
            film.end()
            throw error is Refusal ? error : Refusal.film
        }
        self.film = film
    }

    /// Whether this is the first time that it is asked for.
    private func isFirst(_ permission: String) -> Bool {
        defer { UserDefaults.standard.set(true, forKey: "asked \(permission)") }
        return !UserDefaults.standard.bool(forKey: "asked \(permission)")
    }

    private func openPrivacy(_ page: String) async {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") else { return }
        let how = NSWorkspace.OpenConfiguration()
        how.activates = true
        _ = try? await NSWorkspace.shared.open(url, configuration: how)
    }

    private func carryOut(_ wish: Wish) async throws {
        switch wish.act {
        case "state": return
        case "watch": return try await watch(wish)
        case "ask":
            // One question at a time, which only somebody in front of this Mac can answer: each of them
            // leads to System Settings. macOS shows a question once, later its page has to do.
            if !CGPreflightScreenCaptureAccess() {
                if isFirst("sees") { CGRequestScreenCaptureAccess() } else { await openPrivacy("Privacy_ScreenCapture") }
            } else if !AXIsProcessTrusted() {
                if isFirst("touches") { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) } else { await openPrivacy("Privacy_Accessibility") }
            }
            return
        case "open":
            guard let app = wish.app, let place = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else { throw Refusal.unknown }
            _ = try await NSWorkspace.shared.openApplication(at: place, configuration: .init())
            return
        default: break
        }
        guard AXIsProcessTrusted() else { throw Refusal.touches }
        guard !Screens.isLocked else { throw Refusal.locked }
        let frame = Screens.frame(screen)
        let share = (wish.at ?? []).count >= 2 ? wish.at! : [0.5, 0.5]
        let at = CGPoint(x: frame.minX + min(max(share[0], 0), 1) * (frame.width - 1), y: frame.minY + min(max(share[1], 0), 1) * (frame.height - 1))
        switch wish.act {
        case "click": await Input.click(at, side: wish.side ?? "left", count: wish.count ?? 1)
        case "down": Input.take(at, count: wish.count ?? 1)
        case "move": Input.move(at)
        case "up": Input.letGo(at)
        case "scroll": Input.scroll(wish.by ?? [], wish.phase, speed: wish.speed, at: at, in: frame)
        case "type": await Input.type(wish.text ?? "")
        case "press": guard Input.press(wish.button ?? "", wish.with ?? []) else { throw Refusal.unknown }
        default: throw Refusal.unknown
        }
    }
}

@MainActor
final class Door {
    private let key: String
    private let listener: NWListener
    private var used = Date.now
    private static let idle: TimeInterval = 600

    init(key: String, port: UInt16) throws {
        self.key = key
        let wire = NWProtocolTCP.Options()
        wire.noDelay = true
        let settings = NWParameters(tls: nil, tcp: wire)
        settings.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .init(rawValue: port)!)
        listener = try NWListener(using: settings)
    }

    func open() {
        listener.stateUpdateHandler = { if case .failed = $0 { exit(1) } }
        listener.newConnectionHandler = { connection in
            MainActor.assumeIsolated { Visit(connection, key: self.key) { self.used = .now }.begin() }
        }
        listener.start(queue: .main)
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            MainActor.assumeIsolated { if Date.now.timeIntervalSince(self.used) > Self.idle { exit(0) } }
        }
    }
}

// The port and the key lie in a file that only this account can read, not in the arguments, which everybody on the Mac sees.
struct Meeting: Decodable { var port: UInt16, key: String }
guard CommandLine.arguments.count > 1, let data = FileManager.default.contents(atPath: CommandLine.arguments[1]),
    let meeting = try? JSONDecoder().decode(Meeting.self, from: data), let door = try? Door(key: meeting.key, port: meeting.port)
else { exit(2) }
try? FileManager.default.removeItem(atPath: CommandLine.arguments[1])
NSApplication.shared.setActivationPolicy(.accessory)
door.open()
NSApplication.shared.run()
