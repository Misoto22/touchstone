import MisotoMotion
import MisotoTheme
import SwiftUI

/// Where somebody begins: with a computer, or looking for one.
struct FirstPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var textSize
    /// As the pages were made with.
    @State private var look = Look.chosen

    var body: some View {
        // The fonts are made at one size, so another size makes the pages anew. Where they are is kept in the model.
        Group {
            #if DEBUG
                if CommandLine.arguments.contains("-scenes") { SceneGallery() } else if app.client == nil { ConnectPage() } else { RootView() }
            #else
                if app.client == nil { ConnectPage() } else { RootView() }
            #endif
        }
        .formStyle(.grouped).manners()
        .id(Made(size: textSize, face: look.face, share: look.size))
        .modifier(SettingsDone { look = Look.chosen })
        .onAppear { Look.colour() }
    }
}

private struct Made: Hashable { var size: DynamicTypeSize, face: Look.Face, share: Look.Size }

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Namespace private var tiles

    var body: some View {
        @Bindable var app = app
        Tabs(tiles: tiles)
        .sheet(isPresented: Binding { app.offered != nil } set: { if !$0 { app.offered = nil } }) { ConnectPage().asSheet() }
        .modifier(RemotePlace())
        .sheet(isPresented: Binding { app.iconFor != nil } set: { if !$0 { app.iconFor = nil } }) { if let name = app.iconFor { IconSheet(name: name).asSheet() } }
        .sheet(item: $app.draft) { NewSheet(draft: $0).asSheet() }
    }
}

/// A machine that is used from here.
struct RemotePage: View {
    var remote: Remote

    var body: some View {
        switch remote {
        case .screen(let machine): MacPage(machine: machine)
        case .terminal(let machine): TerminalPage(machine: machine)
        }
    }
}
