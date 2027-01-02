import AVFoundation
import SwiftUI

/// Speech that becomes words while it is spoken. The microphone is this phone's, and the model that hears it runs on the owner's
/// own computer.
@MainActor @Observable
final class Dictation {
    enum State { case off, listening, finishing }

    private(set) var state = State.off
    /// All words so far. The last of them may still change.
    private(set) var words = ""
    /// How loud it was, a tenth of a second each, the latest last.
    private(set) var levels: [Float] = []
    private(set) var lastLevel = Date.distantPast
    var problem: String?

    @ObservationIgnored private var line: URLSessionWebSocketTask?
    @ObservationIgnored private var microphone: Microphone?
    @ObservationIgnored private var work: [Task<Void, Never>] = []
    @ObservationIgnored private var isSettled = false
    #if DEBUG
        /// Said instead of what a microphone hears, for made-up data.
        static var script: [String]?
        /// Heard instead of the microphone: samples as the model wants them.
        static var recording: Data?
    #endif

    func begin(_ client: Client?) async {
        guard state == .off, let client else { return }
        (words, levels, problem, isSettled) = ("", [], nil, false)
        #if DEBUG
            if let script = Self.script { return play(script) }
        #endif
        let microphone = Microphone()
        #if DEBUG
            microphone.recording = Self.recording
        #endif
        guard await microphone.isAllowed() else {
            problem = String(localized: "Touchstone may not use the microphone. Allow it in Settings.")
            return
        }
        let line = URLSession.shared.webSocketTask(with: client.url(of: .dictation))
        do { try microphone.begin() } catch {
            problem = String(localized: "The microphone is in use by another app.")
            return
        }
        (self.line, self.microphone, state) = (line, microphone, .listening)
        line.resume()
        work = [
            Task { [weak self] in
                for await piece in microphone.pieces {
                    self?.take(piece.level)
                    try? await line.send(.data(piece.sound))
                }
                try? await line.send(.string("end"))
            },
            Task { [weak self] in
                while let message = try? await line.receive() {
                    guard case .string(let text) = message, let told = dictationHeard(told: text) else { continue }
                    self?.take(told)
                }
                self?.lost()
            },
        ]
    }

    /// Hears the last of it, and gives all that was said.
    func finish() async -> String {
        guard state == .listening else { return words }
        state = .finishing
        microphone?.end()
        for _ in 0..<80 where !isSettled { try? await Task.sleep(for: .milliseconds(100)) }
        close()
        return words
    }

    func cancel() {
        close()
        words = ""
    }

    private func take(_ told: Heard) {
        if let why = told.problem { problem = why.prefix(1).uppercased() + why.dropFirst() }
        guard let settled = told.settled, let live = told.live else { return }
        let isSpaced = settled.last?.isASCII == true && live.first.map { $0.isASCII && ($0.isLetter || $0.isNumber) } == true
        words = settled + (isSpaced ? " " : "") + live
        if state == .finishing, told.isSettled == true { isSettled = true }
    }

    private func take(_ level: Float) {
        levels.append(level)
        lastLevel = .now
        if levels.count > 120 { levels.removeFirst(levels.count - 120) }
    }

    /// The line is gone. What was said stays.
    private func lost() {
        guard state != .off else { return }
        if state == .listening, problem == nil { problem = String(localized: "The computer stopped listening.") }
        isSettled = true
        if state == .listening { close() }
    }

    private func close() {
        state = .off
        microphone?.end()
        line?.cancel(with: .normalClosure, reason: nil)
        work.forEach { $0.cancel() }
        (line, microphone, work) = (nil, nil, [])
    }

    #if DEBUG
        private func play(_ script: [String]) {
            state = .listening
            work = [Task {
                for (step, said) in script.enumerated() {
                    words = said
                    for beat in 0..<4 {
                        take(Float(0.25 + 0.6 * abs(sin(Double(step * 4 + beat) * 0.9)) * (beat % 2 == 0 ? 1 : 0.5)))
                        if (try? await Task.sleep(for: .milliseconds(100))) == nil { return }
                    }
                }
                isSettled = true
                while !Task.isCancelled { take(0); try? await Task.sleep(for: .milliseconds(100)) }
            }]
        }
    #endif
}

/// What the microphone hears, as the model wants it: 16 000 samples a second, in pieces of a tenth of one.
private final class Microphone: @unchecked Sendable {
    struct Piece: Sendable {
        var sound: Data
        /// From 0 to 1.
        var level: Float
    }

    let pieces: AsyncStream<Piece>
    private let give: AsyncStream<Piece>.Continuation
    private let engine = AVAudioEngine()
    /// Only touched on the thread of the microphone.
    private var rest = Data()

    #if DEBUG
        var recording: Data?
        private var playing: Task<Void, Never>?
    #endif

    private struct Unusable: Error {}
    private static let rate = 16_000.0, piece = 3_200

    init() { (pieces, give) = AsyncStream.makeStream(bufferingPolicy: .unbounded) }

    func isAllowed() async -> Bool {
        #if DEBUG
            if recording != nil { return true }
        #endif
        return await AVAudioApplication.requestRecordPermission()
    }

    func begin() throws {
        #if DEBUG
            if let recording { return play(recording) }
        #endif
        try Sound.listens()
        let input = engine.inputNode, heard = input.outputFormat(forBus: 0)
        guard heard.sampleRate > 0, let wanted = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Self.rate, channels: 1, interleaved: true),
            let converter = AVAudioConverter(from: heard, to: wanted)
        else { throw Unusable() }
        input.installTap(onBus: 0, bufferSize: 2048, format: heard) { [self] buffer, _ in
            let room = AVAudioFrameCount(Double(buffer.frameLength) * Self.rate / heard.sampleRate) + 32
            guard let made = AVAudioPCMBuffer(pcmFormat: wanted, frameCapacity: room) else { return }
            nonisolated(unsafe) var isGiven = false
            nonisolated(unsafe) let given = buffer
            converter.convert(to: made, error: nil) { _, status in
                status.pointee = isGiven ? .noDataNow : .haveData
                defer { isGiven = true }
                return isGiven ? nil : given
            }
            guard let samples = made.int16ChannelData?[0], made.frameLength > 0 else { return }
            rest.append(Data(bytes: samples, count: Int(made.frameLength) * 2))
            while rest.count >= Self.piece {
                let sound = Data(rest.prefix(Self.piece))
                rest = Data(rest.dropFirst(Self.piece))
                give.yield(Piece(sound: sound, level: Self.level(of: sound)))
            }
        }
        engine.prepare()
        try engine.start()
    }

    #if DEBUG
        private func play(_ recording: Data) {
            playing = Task { [give] in
                for from in stride(from: 0, to: recording.count, by: Self.piece) {
                    let sound = Data(recording[from..<min(from + Self.piece, recording.count)])
                    give.yield(Piece(sound: sound, level: Self.level(of: sound)))
                    if (try? await Task.sleep(for: .milliseconds(100))) == nil { return }
                }
            }
        }
    #endif

    func end() {
        #if DEBUG
            playing?.cancel()
        #endif
        guard engine.isRunning else { return give.finish() }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        if !rest.isEmpty { give.yield(Piece(sound: rest, level: 0)) }
        give.finish()
        Sound.rests()
    }

    /// As loud as it seems to an ear: a whisper a little, and a voice most of the way.
    private static func level(of sound: Data) -> Float {
        let sum = sound.withUnsafeBytes { $0.bindMemory(to: Int16.self).reduce(Float(0)) { $0 + pow(Float($1) / 32768, 2) } }
        let loud = 20 * log10(max(sqrt(sum / Float(sound.count / 2)), 1e-5))
        return min(max((loud + 52) / 38, 0), 1)
    }
}
