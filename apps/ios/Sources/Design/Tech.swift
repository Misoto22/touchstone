import MisotoComponents
import MisotoTheme
import SwiftUI

/// Anything known by a mark of its own: a language, a framework, a registry, a service, a provider of models or a system. This is
/// the one place that gives the mark for a name. The pictures are of Simple Icons and, for Grok, of SVG Logos (both CC0); those of the makers of models are of LobeHub Icons (MIT); those of Ubuntu, Linux and Windows are drawn
/// for this app. Where there is no picture, a symbol of the right kind stands for it.
struct Tech: Hashable {
    enum Mark: Hashable {
        /// In the asset catalogue.
        case picture(String)
        case symbol(String)
    }

    var mark: Mark
    /// Nil for a mark that is black, and white in the dark.
    var colour: UInt32?

    /// Nil where nothing is known by that name. A version after the name, as in `Next.js 16`, makes no difference.
    init?(_ name: String) {
        let plain = name.lowercased()
        if let known = Self.known[plain] ?? Self.known[plain.replacing(/\ \d+$/, with: "")] ?? Self.services[plain] {
            (mark, colour) = known
        } else if let known = PackageMarks.mark(plain) {
            (mark, colour) = (.picture(known.picture), known.colour)
        } else {
            return nil
        }
    }

    var ink: Color? { colour.map { Color(ColorPair(light: $0, dark: $0)) } }

    /// For menus and labels, which bring their own size.
    var image: Image {
        switch mark {
        case .picture(let name): Image("Tech/\(name)")
        case .symbol(let name): Image(systemName: name)
        }
    }

    /// What agents are connected to, as its makers call it.
    private static let services: [String: (Mark, UInt32?)] = [
        "gmail": (.picture("gmail"), 0xEA4335), "google drive": (.picture("googledrive"), 0x4285F4), "google calendar": (.picture("googlecalendar"), 0x4285F4),
        "spotify": (.picture("spotify"), 0x1DB954), "uber": (.picture("uber"), nil), "uber eats": (.picture("ubereats"), 0x06A94D), "xero": (.picture("xero"), 0x13B5EA),
        "indeed": (.picture("indeed"), 0x2557D6), "figma": (.picture("figma"), 0xF24E1E), "notion": (.picture("notion"), nil), "linear": (.picture("linear"), 0x5E6AD2),
        "slack": (.picture("slack"), 0xB0407A), "asana": (.picture("asana"), 0xF06A6A), "atlassian": (.picture("atlassian"), 0x2684FF), "clickup": (.picture("clickup"), 0x7B68EE),
        "canva": (.picture("canva"), 0x00B5BD), "airtable": (.picture("airtable"), 0x18BFFF), "hubspot": (.picture("hubspot"), 0xFF7A59), "posthog": (.picture("posthog"), nil),
        "obs": (.picture("obsstudio"), nil), "lightroom": (.picture("adobelightroom"), 0x2D9CDB), "cloudflare developer platform": (.picture("cloudflare"), 0xF38020),
        "claude docs": (.picture("claude"), 0xD97757), "anthropic economic index": (.picture("anthropic"), nil),
    ]

    private static let known: [String: (Mark, UInt32?)] = [
        "python": (.picture("python"), 0x3776AB), "pip": (.picture("python"), 0x3776AB), "fastapi": (.picture("fastapi"), 0x009688), "django": (.picture("django"), 0x2BA977),
        "flask": (.picture("flask"), 0x3BABC3), "starlette": (.picture("python"), 0x3776AB), "jupyter notebook": (.picture("jupyter"), 0xF37626),
        "npm": (.picture("npm"), 0xCB3837), "typescript": (.picture("typescript"), 0x3178C6), "javascript": (.picture("javascript"), 0xC9A800), "node.js": (.picture("nodedotjs"), 0x5FA04E),
        "next.js": (.picture("nextdotjs"), nil), "react": (.picture("react"), 0x149ECA), "next": (.picture("nextdotjs"), nil), "node": (.picture("nodedotjs"), 0x5FA04E), "vue": (.picture("vuedotjs"), 0x4FC08D), "svelte": (.picture("svelte"), 0xFF3E00),
        "sveltekit": (.picture("svelte"), 0xFF3E00), "nuxt": (.picture("nuxt"), 0x00B96B), "astro": (.picture("astro"), 0xBC52EE), "vite": (.picture("vite"), 0x7C5CFF),
        "html": (.picture("html5"), 0xE34F26), "css": (.picture("css"), 0x8A4FC4), "swift": (.picture("swift"), 0xF05138), "rust": (.picture("rust"), nil), "go": (.picture("go"), 0x00A3C4),
        "kotlin": (.picture("kotlin"), 0x7F52FF), "ruby": (.picture("rubygems"), 0xCC342D), "rubygems": (.picture("rubygems"), 0xCC342D), "shell": (.picture("gnubash"), 0x3F9A1F),
        "docker": (.picture("docker"), 0x2496ED), "terraform": (.picture("terraform"), 0x844FBA), "hcl": (.picture("terraform"), 0x844FBA), "actions": (.picture("githubactions"), 0x2088FF),
        "claude": (.picture("claude"), 0xD97757),
        "cargo": (.picture("rust"), nil), "pypi": (.picture("python"), 0x3776AB), 
        "testflight": (.symbol("airplane"), 0x1E8BEF),
        // The owner's own machines as a provider.
        "local": (.symbol("memorychip"), nil),
        "grok": (.picture("grok"), nil), "xai": (.picture("grok"), nil),
        "macos": (.symbol("apple.logo"), nil), "ubuntu": (.picture("ubuntu"), 0xE95420), "linux": (.picture("linux"), nil), "apt": (.picture("linux"), nil),
        "windows": (.picture("windows"), 0x1C86DC),
    ]
}

/// The mark alone, as tall as the words beside it.
struct TechMark: View {
    var tech: Tech
    /// Nil: as tall as the words.
    var size: CGFloat?
    @ScaledMetric(relativeTo: .subheadline) private var usual = 14
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let size = size ?? usual
        tech.image.resizable().scaledToFit().frame(width: size, height: size).foregroundStyle(tech.ink ?? theme.ink).accessibilityHidden(true)
    }
}

/// The mark on a tile, at the start of a row. Without a mark, a symbol stands there.
struct TechIcon: View {
    var name: String
    /// Where it is published, whose mark stands for a package without one of its own.
    var source = ""
    var symbol: String
    var size: CGFloat = Space.icon
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        // With no plate around it a large sign would stand further in than the rows under it.
        let size = Ground.isTable ? min(size, Space.icon) : size
        if let tech = Tech(name) ?? Tech(source) {
            TechMark(tech: tech, size: size * (Ground.isTable ? 0.6 : 0.54)).atStart(of: size)
                .plate((tech.ink ?? theme.ink).opacity(0.12), size)
        } else {
            WorkIcon(symbol: symbol, tint: Hue.gray.tint, size: size)
        }
    }
}

/// Words with the mark of what they name before them, where it has one.
struct Marked: View {
    var words: String
    var name: String

    init(_ words: String, by name: String? = nil) { (self.words, self.name) = (words, name ?? words) }

    var body: some View { Label { Text(verbatim: words) } icon: { Tech(name)?.image } }
}

/// Languages and frameworks with their marks, on as many lines as they need.
struct TechLine: View {
    var names: [String]

    var body: some View {
        FlowLine(spacing: 12) {
            ForEach(names, id: \.self) { name in
                HStack(spacing: 5) {
                    if let tech = Tech(name) { TechMark(tech: tech) }
                    Text(verbatim: name)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Puts its views side by side, and goes on below where the width ends.
struct FlowLine: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = places(of: subviews, within: proposal.width ?? .infinity)
        return CGSize(width: places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, places(of: subviews, within: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }

    private func places(of views: Subviews, within width: CGFloat) -> [CGRect] {
        var x = 0.0, y = 0.0, tallest = 0.0
        return views.map { view in
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { (x, y, tallest) = (0, y + tallest + 4, 0) }
            defer { (x, tallest) = (x + size.width + spacing, max(tallest, size.height)) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}

/// The mark of the language that a file is written in.
struct FileIcon: View {
    var path: String
    var size: CGFloat = Space.icon

    private static let languages = [
        "ts": "typescript", "tsx": "typescript", "mts": "typescript", "js": "javascript", "jsx": "javascript", "mjs": "javascript", "cjs": "javascript", "py": "python", "rs": "rust", "kt": "kotlin", "kts": "kotlin",
        "rb": "ruby", "sh": "shell", "zsh": "shell", "bash": "shell", "htm": "html", "md": "marked", "mdx": "marked", "scss": "css", "ipynb": "jupyter notebook",
    ]

    var body: some View {
        let ending = URL(filePath: path).pathExtension.lowercased()
        TechIcon(name: Self.languages[ending] ?? ending, symbol: ["png", "jpg", "jpeg", "gif", "webp", "heic", "svg"].contains(ending) ? "photo" : "doc.text", size: size)
    }
}
