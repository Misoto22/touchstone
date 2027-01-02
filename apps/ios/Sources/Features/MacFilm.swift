import AVFoundation

/// The screen of a Mac as it comes in, and what is wished of it. It connects again by itself when the line breaks.
@MainActor @Observable
final class MacFilm {
    private(set) var screen: MacScreen?
    /// Why there is nothing, or nothing new.
    private(set) var fault: ScreenFault?
    /// Nil until it was measured.
    private(set) var line: Line?
    /// Why the last wish was not done.
    var problem: String?
    private(set) var isLive = false
    /// Width and height of the pictures. Nil before the first.
    private(set) var size: CGSize?
    @ObservationIgnored let layer = AVSampleBufferDisplayLayer()
    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    /// The service said why there is nothing.
    @ObservationIgnored private var isTold = false
    /// Since it was measured last.
    @ObservationIgnored private var came = (pictures: 0, bytes: 0)
    @ObservationIgnored private var format: CMVideoFormatDescription?
    @ObservationIgnored private var watched: (screen: Int?, width: Int)?

    struct Line: Equatable {
        /// Milliseconds to the computer that runs Touchstone and back.
        var delay: Int
        var pictures: Int
        var megabits: Double

        var strength: Double { delay < 60 ? 1 : delay < 140 ? 0.7 : delay < 300 ? 0.4 : 0.2 }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    /// Until the task it runs in is cancelled.
    func run(_ client: Client?, machine: String) async {
        layer.videoGravity = .resizeAspect
        #if DEBUG
            if let (screen, picture) = Fixture.mac { return show(screen, picture) }
        #endif
        guard let client else { return }
        var tries = 0
        while !Task.isCancelled {
            let socket = Self.session.webSocketTask(with: client.url(of: .screen(machine: machine)))
            socket.maximumMessageSize = 1 << 24
            (self.socket, isTold) = (socket, false)
            socket.resume()
            let measuring = Task { await measure(socket) }
            var why: (any Error)?
            await withTaskCancellationHandler {
                do {
                    while true {
                        take(try await socket.receive())
                        tries = 0
                    }
                } catch { why = error }
            } onCancel: { socket.cancel(with: .goingAway, reason: nil) }
            measuring.cancel()
            (isLive, self.socket, line) = (false, nil, nil)
            // What the service said itself is more exact than that it hung up.
            if !isTold { fault = ScreenFault(why, status: (socket.response as? HTTPURLResponse)?.statusCode) }
            // Soon at first, and never more than eight seconds apart.
            try? await Task.sleep(for: .seconds(min(1 << tries, 8)))
            tries = min(tries + 1, 3)
        }
    }

    private func measure(_ socket: URLSessionWebSocketTask) async {
        var since = ContinuousClock.now
        came = (0, 0)
        while (try? await Task.sleep(for: .seconds(1))) != nil {
            let sent = ContinuousClock.now
            let isBack = await withCheckedContinuation { go in socket.sendPing { go.resume(returning: $0 == nil) } }
            guard isBack, !Task.isCancelled else { return }
            let now = ContinuousClock.now, passed = (now - since) / .seconds(1)
            line = Line(delay: Int((now - sent) / .milliseconds(1)), pictures: Int((Double(came.pictures) / passed).rounded()), megabits: Double(came.bytes) * 8 / 1_000_000 / passed)
            (since, came) = (now, (0, 0))
        }
    }

    /// What is to be seen, and how sharp. The same again changes nothing.
    func watch(_ screen: Int?, width: Int) {
        if let watched, watched.screen == screen, isLive, abs(watched.width - width) * 5 < watched.width { return }
        watched = (screen, width)
        begin()
    }

    private func begin() {
        guard let watched, screen?.sees == true, screen?.isLocked == false else { return }
        tell(.init(act: "watch", screen: watched.screen, width: watched.width))
    }

    /// Goes out in the order in which it was wished.
    func tell(_ wish: MacScreenWish) {
        socket?.send(.string(macScreenWish(wish: wish))) { _ in }
    }

    private func take(_ message: URLSessionWebSocketTask.Message) {
        switch message {
        case .string(let text):
            switch macScreenTold(told: text) {
            case .screen(let now):
                let could = screen.map { $0.sees && !$0.isLocked } ?? false
                screen = now
                fault = !now.sees ? .unseen : now.isLocked ? .locked : nil
                if !isLive || !could { begin() }
            case .refused(let told):
                if told.refused == nil { (fault, isTold) = (.mac(told.code ?? 200, told.problem.prefix(1).uppercased() + told.problem.dropFirst()), true) }
                // The page itself shows what has to be allowed.
                else if told.refused == "film" {
                    (isLive, fault) = (false, .stopped)
                    begin()
                }
                else if told.refused == "unknown" { problem = told.problem.prefix(1).uppercased() + told.problem.dropFirst() }
            case nil: break
            }
        case .data(let piece): take(piece)
        @unknown default: break
        }
    }

    func take(_ piece: Data) {
        let kind = piece.first, rest = piece.dropFirst()
        came = (came.pictures + (kind == UInt8(ascii: "p") ? 0 : 1), came.bytes + piece.count)
        if kind == UInt8(ascii: "p") { return prepare(Data(rest)) }
        guard rest.count > 4, let format else { return }
        let number = rest.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        // Late or broken ones are worth nothing, but the other side has to know that they have come.
        defer { tell(.init(act: "seen", number: number)) }
        guard let sample = Self.sample(Data(rest.dropFirst(4)), format) else { return }
        if layer.sampleBufferRenderer.status == .failed || layer.sampleBufferRenderer.requiresFlushToResumeDecoding {
            layer.sampleBufferRenderer.flush()
            if kind != UInt8(ascii: "k") { return begin() }
        }
        layer.sampleBufferRenderer.enqueue(sample)
        if !isLive { (isLive, fault) = (true, nil) }
    }

    private func prepare(_ told: Data) {
        var sets: [[UInt8]] = [], at = 1
        for _ in 0..<(told.first ?? 0) where at + 2 <= told.count {
            let length = Int(told[at]) << 8 | Int(told[at + 1])
            guard at + 2 + length <= told.count else { return }
            sets.append([UInt8](told[(at + 2)..<(at + 2 + length)]))
            at += 2 + length
        }
        guard let format = try? CMVideoFormatDescription(h264ParameterSets: sets.map { Data($0) }, nalUnitHeaderLength: 4) else { return }
        self.format = format
        let now = CGSize(width: Int(format.dimensions.width), height: Int(format.dimensions.height))
        if size != now { size = now }
    }

    private static func sample(_ film: Data, _ format: CMVideoFormatDescription) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: film.count, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: film.count, flags: 0, blockBufferOut: &block) == noErr, let block,
            film.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: film.count) }) == noErr
        else { return nil }
        var sample: CMSampleBuffer?, size = film.count
        CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
        sample?.showsAtOnce()
        return sample
    }

    #if DEBUG
        private func show(_ screen: MacScreen, _ image: CGImage) {
            self.screen = screen
            line = Line(delay: 42, pictures: 58, megabits: 2.4)
            guard screen.sees, !screen.isLocked else { return }
            layer.contentsGravity = .resizeAspect
            layer.contents = image
            (size, isLive) = (CGSize(width: image.width, height: image.height), true)
        }
    #endif
}

extension CMSampleBuffer {
    /// Without waiting for its time, since it is late the moment it is made.
    fileprivate func showsAtOnce() {
        guard let all = CMSampleBufferGetSampleAttachmentsArray(self, createIfNecessary: true), CFArrayGetCount(all) > 0 else { return }
        let first = unsafeBitCast(CFArrayGetValueAtIndex(all, 0), to: CFMutableDictionary.self)
        CFDictionarySetValue(first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
    }
}
