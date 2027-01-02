import MisotoTheme
import SwiftUI

/// The colours of code: those that the app has for how things stand, as quiet as its words. Most of it has none.
enum CodeInk {
    static func colour(_ tint: CodeTint) -> Color? {
        switch tint {
        case .plain: nil
        case .comment: comment
        case .keyword: keyword
        case .text: text
        case .number: number
        case .name: name
        case .key: key
        }
    }

    private static let comment = Color(ColorPair(light: 0x7C7A75, dark: 0x8C8A86))
    private static let keyword = Color(ColorPair(light: 0xA8386B, dark: 0xF09CBC))
    private static let text = Color(ColorPair(light: 0x1F6B41, dark: 0x88D1A2))
    private static let number = Color(ColorPair(light: 0x875814, dark: 0xE6BD77))
    private static let name = Color(ColorPair(light: 0x1F6CB0, dark: 0x8EBFF3))
    private static let key = Color(ColorPair(light: 0x1B6E78, dark: 0x85CBD3))

    /// Code with its colours, from stretches that are as long as it is.
    static func text(_ code: String, _ runs: [CodeRun]) -> AttributedString {
        var all = AttributedString(), at = code.utf8.startIndex
        for run in runs {
            let end = code.utf8.index(at, offsetBy: Int(run.length), limitedBy: code.utf8.endIndex) ?? code.utf8.endIndex
            var part = AttributedString(code[at..<end])
            part.foregroundColor = colour(run.tint)
            all += part
            at = end
        }
        return all
    }

    /// A command, which is short.
    static func shell(_ command: String) -> AttributedString { text(command, codeLit(code: command, language: .shell, open: 0, isGrowing: false).runs) }

    /// The name of a language as it is usually written, for the head of a block.
    static func name(_ language: String) -> String {
        switch codeLanguage(name: language) {
        case .swift: "Swift"
        case .typeScript: "TypeScript"
        case .javaScript: "JavaScript"
        case .python: "Python"
        case .rust: "Rust"
        case .go: "Go"
        case .shell: "Shell"
        case .json: "JSON"
        case .yaml: "YAML"
        case .css: "CSS"
        case .html: "HTML"
        case .sql: "SQL"
        case .markdown: "Markdown"
        case nil: language.capitalized
        }
    }
}
