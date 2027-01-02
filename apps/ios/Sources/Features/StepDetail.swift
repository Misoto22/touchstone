import MisotoComponents
import MisotoTheme
import SwiftUI

/// What came of a step: the end of what a command said, the lines that are different, what was read or found, or what another agent
/// answered. Long ones begin with a part of it.
struct StepDetail: View {
    var use: Passage.Use
    /// Nil: it is on its way.
    var told: SayingUse?
    var trouble: Trouble?
    @Binding var isWhole: Bool
    @State private var isLate = false
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let told { content(told).transition(.opacity) } else if let trouble { Text(trouble.title).font(.app(.caption)).foregroundStyle(Hue.red.words) } else if isLate { waiting.transition(.opacity) } else { Color.clear.frame(height: 20) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: told == nil) {
            // Most are there before anybody could see that they were not.
            guard told == nil, (try? await Task.sleep(for: .milliseconds(250))) != nil else { return }
            isLate = true
        }
    }

    private var waiting: some View {
        VStack(alignment: .leading, spacing: 4) {
            Awaited(width: 220)
            Awaited(width: 150)
        }
        .font(.app(.caption))
    }

    @ViewBuilder private func content(_ told: SayingUse) -> some View {
        switch told.kind {
        case .command: command(told)
        case .edit: edit(told)
        case .read: read(told)
        case .search: search(told)
        case .agent: agent(told)
        case .other:
            if !told.said.isEmpty { output(told.said, most: 6, fromEnd: false) }
            if !told.answer.isEmpty { output(told.answer, most: 14, fromEnd: false, cut: told.cut) }
        }
        if told.isGoing { Label { Text("Still going") } icon: { Spinner(size: 12) }.labelIconToTitleSpacing(6).font(.app(.caption)).foregroundStyle(theme.secondaryInk) }
    }

    // MARK: each kind

    @ViewBuilder private func command(_ told: SayingUse) -> some View {
        if told.said != use.shown, !told.said.isEmpty {
            Text(CodeInk.shell(told.said)).font(.code(.caption)).foregroundStyle(theme.ink).lineLimit(isWhole ? nil : 6).textSelection(.enabled)
        }
        if !told.answer.isEmpty { output(told.answer, most: 14, fromEnd: true, cut: told.cut) } else if !told.isGoing { aside("It said nothing") }
    }

    @ViewBuilder private func edit(_ told: SayingUse) -> some View {
        ForEach(told.files, id: \.path) { file in
            VStack(alignment: .leading, spacing: 0) {
                FileLine(file: file)
                if file.pieces.isEmpty { aside(file.isBinary ? "Not shown as text" : "Nothing in it is different").padding(.leading, 12).padding(.bottom, 8) }
                lines(file, most: 24)
            }
            .sheetOfCode()
        }
        if !told.answer.isEmpty { Text(verbatim: told.answer).font(.code(.caption)).foregroundStyle(Hue.red.words).textSelection(.enabled) }
    }

    @ViewBuilder private func read(_ told: SayingUse) -> some View {
        if let file = told.files.first, let first = file.pieces.first?.lines.first?.new, let last = file.pieces.last?.lines.last?.new {
            VStack(alignment: .leading, spacing: 0) {
                FileLine(file: file, note: told.lines > 0 ? Text("\(first)–\(last) of \(told.lines)") : Text(verbatim: "\(first)–\(last)"))
                lines(file, most: 12, isRead: true)
            }
            .sheetOfCode()
        } else if told.files.first?.isBinary == true { aside("Not shown as text") } else { output(told.answer, most: 6, fromEnd: false) }
    }

    @ViewBuilder private func search(_ told: SayingUse) -> some View {
        if told.hits.isEmpty { aside(told.isGoing ? "" : "Nothing found") } else {
            let shown = isWhole ? told.hits : Array(told.hits.prefix(8)), found = told.said.isEmpty ? nil : Found(words: told.said)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.offset) { at, hit in
                    if !hit.path.isEmpty, at == 0 || shown[at - 1].path != hit.path { FileName(path: hit.path).padding(.top, at == 0 ? 4 : 6) }
                    if !hit.text.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            Text(verbatim: hit.line.map(String.init) ?? "").foregroundStyle(theme.colors.tertiaryInk).frame(width: 40, alignment: .trailing)
                            let words = AttributedString(hit.text.trimmingCharacters(in: .whitespaces))
                            Text(found?.marked(words, at: 0) ?? words).foregroundStyle(theme.ink).lineLimit(1)
                        }
                        .font(.code(.caption)).padding(.vertical, 2.5)
                    }
                }
                let left = told.hits.count - shown.count
                if left > 0 { MoreButton("\(left) more") { isWhole = true } } else if told.more > 0 { aside("\(told.more) more are not shown").padding(.leading, 12).padding(.vertical, 6) }
            }
            .padding(.bottom, 4).sheetOfCode()
        }
    }

    @ViewBuilder private func agent(_ told: SayingUse) -> some View {
        if !told.said.isEmpty {
            Text(verbatim: told.said).font(.app(.footnote)).foregroundStyle(theme.secondaryInk).lineLimit(isWhole ? nil : 3).textSelection(.enabled)
        }
        if !told.answer.isEmpty {
            let isLong = told.answer.utf8.count > 1_600 && !isWhole
            VStack(alignment: .leading, spacing: 0) {
                Prose(isLong ? String(told.answer.prefix(1_200)) + "…" : told.answer).padding(12)
                if isLong { MoreButton("Show all") { isWhole = true } } else if told.cut > 0 { aside("The rest is too long to show here").padding([.leading, .bottom], 12) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).sheetOfCode()
        }
    }

    // MARK: parts

    private func output(_ text: String, most: Int, fromEnd: Bool, cut: Int = 0) -> some View {
        let all = text.split(separator: "\n", omittingEmptySubsequences: false), isShort = isWhole || all.count <= most + 2
        let more = MoreButton("Show all \(all.count) lines", symbol: fromEnd ? "chevron.up" : "chevron.down") { isWhole = true }
        return VStack(alignment: .leading, spacing: 0) {
            if fromEnd, !isShort { more } else if fromEnd, cut > 0 { aside("What came before is not shown").padding([.leading, .top], 12) }
            ScrollView(.horizontal) {
                Text(verbatim: isShort ? text : (fromEnd ? all.suffix(most) : all.prefix(most)).joined(separator: "\n")).font(.code(.caption)).lineSpacing(2).foregroundStyle(theme.ink.opacity(0.86)).textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.top, fromEnd && !isShort ? 0 : 10).padding(.bottom, !fromEnd && !isShort ? 0 : 10)
            }
            .scrollIndicators(.hidden)
            if !fromEnd, !isShort { more } else if !fromEnd, cut > 0 { aside("The rest is too long to show here").padding([.leading, .bottom], 12) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).sheetOfCode()
    }

    @ViewBuilder private func lines(_ file: ChangesFile, most: Int, isRead: Bool = false) -> some View {
        let all = file.pieces.reduce(0) { $0 + $1.lines.count }, isShort = isWhole || all <= most + 4
        if all > 0 { DiffLines(file: file, most: isShort ? .max : most, isRead: isRead) }
        if !isShort { MoreButton("Show all \(all) lines") { isWhole = true } } else if file.isCut { aside("The rest is too long to show here").padding(.leading, 12).padding(.vertical, 8) }
    }

    private func aside(_ words: LocalizedStringResource) -> some View { Text(words).font(.app(.caption)).foregroundStyle(theme.secondaryInk) }
}

/// The file that a step was about, and the way to all that is different in it.
struct FileLine: View {
    var file: ChangesFile
    /// In place of how much of it is different.
    var note: Text?
    @Environment(\.filesOf) private var files
    @Environment(\.openURL) private var openURL
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let link = files == nil ? nil : PathLinks.url(file.path)
        Button { if let link { openURL(link) } } label: {
            HStack(spacing: 8) {
                FileName(path: file.path, isPadded: false)
                Spacer(minLength: 8)
                (note ?? Text(verbatim: "")).monospacedDigit().foregroundStyle(theme.secondaryInk)
                if note == nil { Counted(added: file.added, removed: file.removed) }
                if link != nil { Image(systemName: "arrow.up.forward").imageScale(.small).foregroundStyle(theme.colors.tertiaryInk) }
            }
            .font(.app(.caption)).padding(.horizontal, 12).frame(height: 32).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(link == nil)
    }
}

private struct FileName: View {
    var path: String
    var isPadded = true
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            FileIcon(path: path, size: 20)
            Text(verbatim: path).font(.app(.caption, .medium)).foregroundStyle(theme.ink).lineLimit(1).truncationMode(.head)
        }
        .padding(.horizontal, isPadded ? 12 : 0).frame(height: isPadded ? 26 : nil)
    }
}

extension View {
    /// What holds lines that somebody else wrote.
    fileprivate func sheetOfCode() -> some View { modifier(SheetOfCode()) }
}

private struct SheetOfCode: ViewModifier {
    @Environment(\.misotoTheme) private var theme
    func body(content: Content) -> some View { content.background(theme.ink.opacity(0.035), in: .rect(cornerRadius: 10, style: .continuous)).clipShape(.rect(cornerRadius: 10, style: .continuous)) }
}
