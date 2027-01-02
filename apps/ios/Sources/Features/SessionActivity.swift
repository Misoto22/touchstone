import MisotoComponents
import MisotoTheme
import SwiftUI

/// What a session has going on behind, and which files it changed, as far as it was read.
struct SessionActivity: View {
    var reader: SessionReader
    @Environment(\.dismiss) private var dismiss
    @Environment(\.misotoTheme) private var theme

    private struct Changed: Identifiable {
        var path: String
        var times: Int
        var id: String { path }
    }

    private var uses: [Passage.Use] { reader.passages.flatMap { passage -> [Passage.Use] in if case .did(_, let uses) = passage { uses } else { [] } } }
    private var changed: [Changed] {
        let paths = uses.filter { ["Edit", "Write", "MultiEdit", "NotebookEdit"].contains($0.tool) && !$0.text.isEmpty }.map(\.text)
        return Dictionary(grouping: paths) { $0 }.map { Changed(path: $0.key, times: $0.value.count) }.sorted { ($1.times, $0.path) < ($0.times, $1.path) }
    }

    var body: some View {
        NavigationStack {
            SheetPage(Text("Activity"), leaves: .done) {
                    let behind = Array(uses.filter(\.isBehind).reversed())
                    let going = behind.filter { reader.isGoing($0) }, over = behind.filter { !reader.isGoing($0) }
                    if behind.isEmpty, changed.isEmpty { EmptyScene("Nothing to show yet", systemImage: "square.on.square.dashed", description: Text("Background tasks and changed files show up here.")) }
                    ShortSection("In the background", items: going, most: 6) { row($0, isGoing: true) }
                    ShortSection("Finished tasks", items: over, most: 5) { row($0, isGoing: false) }
                    ShortSection("Changed files", items: changed, most: 6) { file in
                        let url = URL(filePath: file.path)
                        Row(title: Text(verbatim: url.lastPathComponent)) { FileIcon(path: file.path) } detail: {
                            Text(verbatim: file.path).lineLimit(1).truncationMode(.head)
                        } end: { Text("\(file.times)×").monospacedDigit() } under: {}
                    }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ use: Passage.Use, isGoing: Bool) -> some View {
        let isAgent = use.tool != "Bash"
        return Row(title: Text(verbatim: use.text.isEmpty ? use.tool : use.text)) {
            WorkIcon(symbol: isAgent ? "sparkles" : "terminal", tint: (isGoing ? Hue.blue : use.ok == false ? .red : .gray).tint, size: Space.icon)
        } detail: {
            (isAgent ? Text("Agent") : Text("Command")).oneLine()
        } end: {
            if isGoing { Spinner(size: 18) } else if let ok = use.ok { Image(systemName: ok ? "checkmark" : "xmark").foregroundStyle((ok ? Hue.green : .red).words).accessibilityLabel(ok ? Text("Done") : Text("Failed")) }
        } under: {}
    }
}
