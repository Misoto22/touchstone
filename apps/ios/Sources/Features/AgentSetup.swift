import MisotoComponents
import MisotoTheme
import SwiftUI

/// A project without agents: what each would do here, and how to let them in, which is decided at the computer.
struct AgentSetup: View {
    var project: Project
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        RowSection("What agents can do here") {
            offer("audit", "Finds wrong results and lost data, and proves each fix with a test")
            offer("security", "Looks for ways in, and closes them")
            offer("docs", "Keeps the documents true to the code")
            offer("devops", "Repairs checks that fail on GitHub")
            offer(Run.request, "Does what you write down here")
        }
        VStack(alignment: .leading, spacing: Space.title) {
            SectionTitle(title: Text("Let them in"))
            VStack(alignment: .leading, spacing: 18) {
                step(1, "On your computer, once:", project.repositories.map { "touchstone adopt \($0.repository)" }.joined(separator: "\n"))
                step(2, "Let them work, for as long as this runs:", "touchstone watch --all")
                Text("Here they show up once touchstone serve --all runs.").font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
            }
            .padding(Space.margin)
            .card()
        }
    }

    private func offer(_ name: String, _ words: LocalizedStringResource) -> some View {
        Row(title: AgentLook(name).title) {
            AgentIcon(name: name)
        } detail: {
            Text(words).fixedSize(horizontal: false, vertical: true)
        } end: {
        } under: {
        }
    }

    private func step(_ number: Int, _ words: LocalizedStringResource, _ command: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(number). \(Text(words))").font(.app(.subheadline)).foregroundStyle(theme.ink).fixedSize(horizontal: false, vertical: true)
            Command(text: command)
        }
    }
}

/// Something to type at the computer. It can be copied, and pasted there.
private struct Command: View {
    var text: String
    @State private var copies = 0
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(alignment: .top) {
            Text(verbatim: text).font(.code(.footnote)).foregroundStyle(theme.ink).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
            Button("Copy", systemImage: copies > 0 ? "checkmark" : "doc.on.doc") {
                Clipboard.put(text)
                copies += 1
            }
            .labelStyle(.iconOnly).font(.footnote).foregroundStyle(theme.secondaryInk).frame(width: 44, height: 40).contentTransition(.symbolEffect(.replace))
            .sensoryFeedback(.success, trigger: copies)
        }
        .padding(.leading, 12)
        .background(theme.paper, in: .rect(cornerRadius: 10, style: .continuous))
    }
}
