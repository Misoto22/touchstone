import SwiftUI

/// Sessions under their titles, as the owner chose.
struct TalkGroups: View {
    var talks: [Talk]
    var order = TalkOrder()
    var namesProject = true
    var at: Date
    @Environment(AppModel.self) private var app

    var body: some View {
        ForEach(order.sections(of: talks, in: app, at: at)) { section in
            ShortSection(section.title, items: section.talks, most: section.most, texts: { [$0.name, $0.project, $0.folder] }) { TalkLine(talk: $0, at: at, namesProject: namesProject && order.group != .project) }
        }
    }
}
