import SwiftUI

/// An icon that is put together here: a sign on a colour. It is kept as a picture, like one from a file.
struct Logo: Equatable {
    enum Sign: Hashable { case emoji(String), symbol(String), letter(String) }

    var sign: Sign
    var ground: Color

    @MainActor func png() -> Data? {
        let renderer = ImageRenderer(content: LogoFace(logo: self, size: 512))
        renderer.scale = 1
        return renderer.cgImage.flatMap(Pixels.png)
    }
}

struct LogoFace: View {
    var logo: Logo
    var size: CGFloat
    @Environment(\.self) private var environment

    var body: some View {
        sign.frame(width: size, height: size).background(logo.ground.gradient)
    }

    @ViewBuilder private var sign: some View {
        switch logo.sign {
        case .emoji(let text): Text(verbatim: text).font(.system(size: size * 0.58))
        case .symbol(let name): Image(systemName: name).font(.system(size: size * 0.46, weight: .semibold)).foregroundStyle(ink)
        case .letter(let text): Text(verbatim: text).font(.system(size: size * 0.5, weight: .bold, design: .rounded)).foregroundStyle(ink)
        }
    }

    /// What can be read on that colour.
    private var ink: Color {
        let colour = logo.ground.resolve(in: environment)
        return 0.2126 * colour.linearRed + 0.7152 * colour.linearGreen + 0.0722 * colour.linearBlue > 0.5 ? Color(white: 0.12) : .white
    }
}

extension Logo {
    static let grounds: [Color] = [
        0xE5484D, 0xE8743B, 0xE2A336, 0x3E9B5F, 0x1F9AA0, 0x2F7FD0, 0x5B5BD6, 0x8E4EC6, 0xD6409F, 0x8D6E5A, 0x6F737B, 0x1E1F22, 0xF1EFEA,
    ].map(colour)

    private static func colour(_ hex: Int) -> Color {
        func part(_ shift: Int) -> Double { Double(hex >> shift & 255) / 255 }
        return Color(.sRGB, red: part(16), green: part(8), blue: part(0))
    }

    static let emojis = [
        "🚀", "✨", "🔥", "⚡️", "🌟", "💎", "🎯", "🏆", "🧠", "🤖", "👾", "🛠️", "⚙️", "🔬", "🧪", "🔭", "📚", "📝", "📈", "💼", "💰", "🛒", "🏠", "🗺️", "✈️", "🚗", "📷", "🎬", "🎵", "🎮",
        "🎨", "🧩", "💬", "💡", "🔒", "☁️", "🌙", "☀️", "🌊", "🌸", "🌿", "🍀", "🍋", "🍑", "☕️", "🍜", "🐱", "🐶", "🦊", "🐼", "🦉", "🐳", "🐝", "🦋",
    ]

    static let symbols = [
        "sparkles", "bolt.fill", "flame.fill", "star.fill", "heart.fill", "leaf.fill", "moon.fill", "sun.max.fill", "cloud.fill", "drop.fill", "globe", "map.fill", "airplane", "car.fill", "house.fill", "building.2.fill",
        "briefcase.fill", "cart.fill", "creditcard.fill", "chart.bar.fill", "chart.pie.fill", "book.fill", "doc.text.fill", "pencil", "paintbrush.fill", "camera.fill", "photo.fill", "film.fill", "music.note", "gamecontroller.fill", "message.fill", "envelope.fill",
        "person.2.fill", "brain.fill", "cpu.fill", "server.rack", "terminal.fill", "chevron.left.forwardslash.chevron.right", "hammer.fill", "wrench.and.screwdriver.fill", "gearshape.fill", "shippingbox.fill", "puzzlepiece.fill", "cube.fill", "lock.fill", "key.fill", "shield.fill", "lightbulb.fill",
        "flag.fill", "bell.fill", "cat.fill", "dog.fill", "bird.fill", "fish.fill",
    ]
}
