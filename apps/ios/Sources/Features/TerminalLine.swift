import SwiftTerm
import SwiftUI

/// A terminal on a machine. Where that machine has `tmux`, what runs in it goes on while nobody looks.
@MainActor @Observable
final class TerminalLine: NSObject {
    enum State: Equatable {
        case opening, open, lost, ended, shut(String)

        var isBroken: Bool { if case .shut = self { true } else { self == .lost } }
    }

    private(set) var state = State.opening
    private(set) var title = ""
    /// The next key counts with Control.
    var holdsControl = false { didSet { if view.controlModifier != holdsControl { view.controlModifier = holdsControl } } }
    @ObservationIgnored let view = TerminalView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), font: nil)
    @ObservationIgnored private var wantsOtherArrows = false
    @ObservationIgnored private var line: URLSessionWebSocketTask?

    override init() {
        super.init()
        view.terminalDelegate = self
        view.dress()
        // The blue of a folder is hard to read on black.
        view.minimumContrastRatio = 4
        size = 12
    }

    /// Of its letters, in points.
    var size: CGFloat = 0 { didSet { view.letters(min(max(size, 7), 24)) } }

    /// Until the task it runs in is cancelled. It comes back by itself when the line breaks, but not when the shell was ended.
    func run(_ client: Client?, machine: String) async {
        #if DEBUG
            if let text = Fixture.terminal {
                view.feed(text: text)
                state = .open
                return
            }
        #endif
        guard let client else { return }
        var misses = 0
        while !Task.isCancelled, state != .ended {
            let now = view.terminalDimensions
            let line = URLSession.shared.webSocketTask(with: client.url(of: .terminal(machine: machine, columns: now.cols, rows: now.rows)))
            self.line = line
            line.resume()
            var isFirst = true
            await withTaskCancellationHandler {
                while let message = try? await line.receive() {
                    if isFirst, state != .opening { view.feed(text: "\u{1b}c") }
                    (isFirst, misses) = (false, 0)
                    take(message)
                }
            } onCancel: { line.cancel(with: .goingAway, reason: nil) }
            self.line = nil
            guard state != .ended, !Task.isCancelled else { return }
            misses += 1
            state = misses > 2 ? .shut(String(localized: "The computer did not answer.")) : .lost
            try? await Task.sleep(for: .seconds(misses > 2 ? 3 : 1))
        }
    }

    func begin() { state = .opening }

    func take(_ message: URLSessionWebSocketTask.Message) {
        switch message {
        case .data(let data):
            if state != .open { state = .open }
            note(data)
            view.feed(byteArray: ArraySlice(data))
        case .string(let text): if terminalHasEnded(told: text) { state = .ended }
        @unknown default: break
        }
    }

    func type(_ bytes: [UInt8]) { line?.send(.data(Data(bytes))) { _ in } }
    func type(_ text: String) { type(Array(text.utf8)) }

    /// An arrow as the program there wants it.
    func arrow(_ letter: String) { type(arrowBytes(letter)) }
    func arrowBytes(_ letter: String) -> String { "\u{1b}" + (wantsOtherArrows ? "O" : "[") + letter }

    /// The program there says which arrows it wants, and the view keeps that to itself.
    private func note(_ data: Data) {
        let on = data.range(of: Data("\u{1b}[?1h".utf8), options: .backwards), off = data.range(of: Data("\u{1b}[?1l".utf8), options: .backwards)
        if on != nil || off != nil { wantsOtherArrows = (on?.lowerBound ?? -1) > (off?.lowerBound ?? -1) }
    }
}

extension TerminalLine: @MainActor TerminalViewDelegate {
    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        type(Array(data))
        if holdsControl != source.controlModifier { holdsControl = source.controlModifier }
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        guard newCols >= 10, newRows >= 4 else { return }
        line?.send(.string(terminalSize(columns: newCols, rows: newRows))) { _ in }
    }

    func setTerminalTitle(source: TerminalView, title: String) { self.title = title }
    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
        // What a program prints may be anything, and only websites are opened.
        guard let url = URL(string: request.link), ["http", "https"].contains(url.scheme?.lowercased()) else { return }
        TerminalView.open(url)
    }

    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    func clipboardCopy(source: TerminalView, content: Data) { if let text = String(data: content, encoding: .utf8) { Clipboard.put(text) } }
    /// What lies on the clipboard here is nobody's business there.
    func clipboardRead(source: TerminalView) -> Data? { nil }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
