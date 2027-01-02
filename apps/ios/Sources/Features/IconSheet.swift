import MisotoComponents
import MisotoMotion
import MisotoTheme
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// In a menu: gives a project or folder another icon.
struct IconButton: View {
    var name: String
    @Environment(AppModel.self) private var app

    var body: some View { Button("Change icon", systemImage: "app.dashed") { app.iconFor = name } }
}

/// The icon as it is, and another one: an emoji or a symbol on a colour, or a picture.
struct IconSheet: View {
    var name: String
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.misotoTheme) private var theme
    @State private var kind = Kind.emoji
    @State private var logo: Logo?
    @State private var ground = Logo.grounds[5]
    @State private var written = ""
    @State private var showsPhotos = false
    @State private var showsFiles = false
    @State private var chosen: PhotosPickerItem?
    @State private var isSaving = false
    @State private var problem: String?

    private enum Kind { case emoji, symbol, picture }
    private static let face: CGFloat = 88, cell: CGFloat = 40

    var body: some View {
        NavigationStack {
            SheetPage(Text(verbatim: name), leaves: .close) {
                preview.frame(maxWidth: .infinity)
                PageTabs(selection: $kind, choices: [.init(value: .emoji, name: "Emoji", symbol: "face.smiling"), .init(value: .symbol, name: "Symbol", symbol: "star"), .init(value: .picture, name: "Picture", symbol: "photo")])
                switch kind {
                case .emoji:
                    grounds
                    TextField("Any emoji", text: $written).seeking()
                        .onChange(of: written) {
                            guard let last = written.last(where: \.isEmoji) else { return }
                            take(.emoji(String(last)))
                            written = ""
                        }
                    grid(Logo.emojis.map(Logo.Sign.emoji))
                case .symbol:
                    grounds
                    grid([.letter(String(name.prefix(1)).uppercased())] + Logo.symbols.map(Logo.Sign.symbol))
                case .picture:
                    VStack(spacing: 0) {
                        row(Text("Photos"), "photo.on.rectangle", .blue) { showsPhotos = true }
                        Between()
                        row(Text("Files"), "folder", .amber) { showsFiles = true }
                        if app.icons.own[name.lowercased()] != nil {
                            Between()
                            row(Text("Use its own again"), "arrow.uturn.backward", .gray) { Task { await save(nil) } }
                        }
                    }
                    .rows().disabled(isSaving)
                }
            } action: {
                Button("Use", systemImage: "checkmark") { Task { await save(logo?.png()) } }.disabled(logo == nil || isSaving)
            }
        }
        .presentationDetents([.large]).presentationDragIndicator(.visible)
        .photosPicker(isPresented: $showsPhotos, selection: $chosen, matching: .images)
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.image]) { result in
            guard let file = try? result.get() else { return }
            let isOpened = file.startAccessingSecurityScopedResource()
            defer { if isOpened { file.stopAccessingSecurityScopedResource() } }
            let data = try? Data(contentsOf: file)
            Task { await take(data) }
        }
        .onChange(of: chosen) {
            guard let item = chosen else { return }
            chosen = nil
            Task {
                isSaving = true
                await take(try? await item.loadTransferable(type: Data.self))
            }
        }
        .refusal($problem)
        .sensoryFeedback(.selection, trigger: logo)
    }

    private var preview: some View {
        let shape = RoundedRectangle(cornerRadius: Self.face * 0.27, style: .continuous)
        return ZStack {
            if let logo { LogoFace(logo: logo, size: Self.face).clipShape(shape).id(logo.sign).transition(.scale(scale: 0.8).combined(with: .opacity)) } else { TalkTile(name: name, size: Self.face) }
        }
        .frame(width: Self.face, height: Self.face)
        .opacity(isSaving ? 0.35 : 1).overlay { if isSaving { Spinner() } }
        .animation(Moves.choice, value: logo).animation(Moves.news, value: isSaving)
        .accessibilityHidden(true)
    }

    private var grounds: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 32), spacing: 6)], spacing: 6) {
            ForEach(Array(Logo.grounds.enumerated()), id: \.offset) { place, colour in
                Button {
                    ground = colour
                    logo?.ground = colour
                } label: {
                    Circle().fill(colour).overlay { Circle().strokeBorder(theme.hairline) }.frame(width: 24, height: 24)
                        .padding(4).overlay { if colour == ground { Circle().strokeBorder(theme.ink.opacity(0.7), lineWidth: 1.5) } }.contentShape(.circle)
                }
                .buttonStyle(.plain).accessibilityLabel(Text("Colour \(place + 1)")).accessibilityAddTraits(colour == ground ? .isSelected : [])
            }
        }
    }

    private func grid(_ signs: [Logo.Sign]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.cell), spacing: 4)], spacing: 4) {
            ForEach(signs, id: \.self) { sign in
                let isOn = logo?.sign == sign
                Button { take(sign) } label: {
                    face(sign).frame(width: Self.cell, height: Self.cell)
                        .background(theme.ink.opacity(isOn ? 0.1 : 0), in: .rect(cornerRadius: 8, style: .continuous)).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private func face(_ sign: Logo.Sign) -> some View {
        switch sign {
        case .emoji(let text): Text(verbatim: text).font(.system(size: 24))
        case .symbol(let symbol): Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(theme.ink)
        case .letter(let text): Text(verbatim: text).font(.system(size: 19, weight: .bold, design: .rounded)).foregroundStyle(theme.ink)
        }
    }

    private func row(_ title: Text, _ symbol: String, _ hue: Hue, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Row(title: title, way: .on) { WorkIcon(symbol: symbol, tint: hue.tint, size: Space.icon) } detail: {} end: {} under: {} }.buttonStyle(Pressable())
    }

    private func take(_ sign: Logo.Sign) { logo = Logo(sign: sign, ground: ground) }

    private func take(_ data: Data?) async {
        guard let data, let icon = Pixels.read(data, most: 2048).flatMap(Pixels.squareIcon) else {
            (isSaving, problem) = (false, String(localized: "This file could not be read."))
            return
        }
        await save(icon)
    }

    private func save(_ png: Data?) async {
        guard let client = app.client else { return }
        isSaving = true
        defer { isSaving = false }
        problem = await whyRefused { try await client.perform(.setIcon(name: name, png: png)) }
        await app.icons.readOwn(from: client, atOnce: true)
        if problem == nil { dismiss() }
    }
}

extension Character {
    /// Drawn as a picture by itself. Digits are emoji too, as Unicode sees it.
    fileprivate var isEmoji: Bool { unicodeScalars.first.map { $0.properties.isEmojiPresentation || ($0.properties.isEmoji && unicodeScalars.count > 1) } ?? false }
}
