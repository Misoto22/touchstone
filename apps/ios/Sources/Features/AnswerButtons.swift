import AVFoundation
import MisotoMotion
import MisotoTheme
import NaturalLanguage
import SwiftUI

/// What can be done with the last answer: taken along, or heard.
struct AnswerButtons: View {
    var text: String
    @State private var copies = 0
    @State private var voice = Voice()
    /// Takes words of it into the field.
    var quote: (String) -> Void
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 2) {
            button("Copy", copies > 0 ? "checkmark" : "square.on.square") {
                Clipboard.put(text)
                copies += 1
            }
            button(voice.isSpeaking ? "Stop reading" : "Read aloud", voice.isSpeaking ? "stop.fill" : "speaker.wave.2") { voice.isSpeaking ? voice.stop() : voice.read(text) }
        }
        .choosesWords(of: text, quote)
        .padding(.leading, -12).padding(.top, -10).sensoryFeedback(.success, trigger: copies)
        .task(id: copies) {
            guard copies > 0, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            withAnimation(Moves.room) { copies = 0 }
        }
        .onDisappear { voice.stop() }
    }

    private func button(_ title: LocalizedStringKey, _ symbol: String, act: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol) { withAnimation(Moves.choice) { act() } }
            .labelStyle(.iconOnly).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).contentTransition(.symbolEffect(.replace)).buttonStyle(.plain)
            .frame(width: 40, height: 40).contentShape(.rect)
    }
}

/// Reads an answer with the voices of the phone.
@MainActor @Observable
private final class Voice: NSObject, AVSpeechSynthesizerDelegate {
    private(set) var isSpeaking = false
    @ObservationIgnored private lazy var synthesizer = { let one = AVSpeechSynthesizer(); one.delegate = self; return one }()

    func read(_ text: String) {
        // Code is for the eye.
        let words = text.replacing(/```[\s\S]*?(```|$)/, with: " ").replacing(/\[([^\]]*)\]\([^)]*\)/) { String($0.output.1) }.replacing(/[*_`#|>]+/, with: " ")
        let language = NLLanguageRecognizer.dominantLanguage(for: words)
        let spoken = AVSpeechUtterance(string: words)
        spoken.voice = AVSpeechSynthesisVoice(language: language == .simplifiedChinese || language == .traditionalChinese ? "zh-CN" : language?.rawValue)
        Sound.speaks()
        synthesizer.speak(spoken)
        isSpeaking = true
    }

    func stop() {
        guard isSpeaking else { return }
        synthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
    }

    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didFinish _: AVSpeechUtterance) { Task { @MainActor in self.isSpeaking = false } }
}
