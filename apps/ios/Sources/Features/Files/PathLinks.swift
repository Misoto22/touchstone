import MisotoTheme
import SwiftUI

// A file that is named somewhere opens with a tap, at the line that is named with it.

extension EnvironmentValues {
    /// Where the files are that are named on this page.
    @Entry var filesOf: FilesOf?
}

enum PathLinks {
    private static let scheme = "path"

    static func url(_ words: String) -> URL? { words.addingPercentEncoding(withAllowedCharacters: .alphanumerics).flatMap { URL(string: "\(scheme):\($0)") } }

    /// What such a link names.
    static func file(_ url: URL) -> FileMention? {
        guard url.scheme == scheme else { return nil }
        let words = url.absoluteString.dropFirst(scheme.count + 1).removingPercentEncoding ?? ""
        return fileMention(words: words) ?? FileMention(path: words, line: nil)
    }

    /// Dots under it, since a path looks like any other code.
    private static func lead(_ said: inout AttributedString, _ place: Range<AttributedString.Index>, _ url: URL?) {
        said[place].link = url
        said[place].underlineStyle = Text.LineStyle(pattern: .dot)
    }

    /// Code that is the name of a file leads to it, and so does a path in the middle of a sentence.
    static func linked(_ said: AttributedString) -> AttributedString {
        var said = said
        for run in said.runs where run.link == nil {
            let words = String(said[run.range].characters)
            if run.inlinePresentationIntent?.contains(.code) == true {
                if fileMention(words: words) != nil { lead(&said, run.range, url(words)) }
            } else if words.contains("/") {
                for word in words.matches(of: /[^\s,;()"'“”‘’，。；：（）、]+/) where word.output.contains("/") {
                    let path = word.output.trimmingCharacters(in: CharacterSet(charactersIn: ".:!?"))
                    guard fileMention(words: path) != nil, let place = said[run.range].range(of: path) else { continue }
                    lead(&said, place, url(path))
                }
            }
        }
        return said
    }
}

extension View {
    /// The files that are named on this page open from it.
    func opensFiles(of files: FilesOf) -> some View { modifier(OpensFiles(files: files)) }

    /// What it says is the name of a file, where it is one.
    func leadsToFile(_ words: String?) -> some View { modifier(LeadsToFile(words: words)) }

    /// What is to go into the next message goes to the end of what is written.
    func takesMentions(of talk: TalkKey, into wording: Wording) -> some View { modifier(TakesMentions(talk: talk, wording: wording)) }
}

private struct OpensFiles: ViewModifier {
    var files: FilesOf
    @Environment(\.way) private var way
    @Environment(\.openURL) private var openURL
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.environment(\.filesOf, files).environment(\.openURL, OpenURLAction { url in
            if let file = PathLinks.file(url) { app.open(FileKey(of: files, path: file.path), line: file.line, from: way) } else { openURL(url) }
            return .handled
        })
    }
}

/// Over the sign of a file, where the rest of its line does something else.
struct OpensFile: View {
    var path: String
    @State private var isOver = false
    @Environment(\.openURL) private var openURL
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Button { if let url = PathLinks.url(path) { openURL(url) } } label: {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.ink.opacity(isOver ? 0.08 : 0)).padding(.vertical, 8).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isOver = $0 }.help(Text("Open the file")).accessibilityLabel(Text("Open the file"))
    }
}

private struct LeadsToFile: ViewModifier {
    var words: String?
    @Environment(\.filesOf) private var files
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        if files != nil, let words, fileMention(words: words) != nil, let url = PathLinks.url(words) {
            content.contentShape(.rect).simultaneousGesture(TapGesture().onEnded { openURL(url) })
                .accessibilityAddTraits(.isLink).accessibilityAction { openURL(url) }
        } else { content }
    }
}

private struct TakesMentions: ViewModifier {
    var talk: TalkKey
    var wording: Wording
    @Environment(\.way) private var way
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.onChange(of: app.files.mentions[talk], initial: true) {
            guard let path = app.files.mentions.removeValue(forKey: talk) else { return }
            let text = wording.text
            wording.put(text + (text.isEmpty || text.last?.isWhitespace == true ? "" : " ") + "@\(path) ")
            app.writesIn = way
        }
    }
}
