#if DEBUG
import CoreGraphics
import CoreText
import Foundation
import SwiftUI

/// Files that are made up: those of `fixtures.json`, and some that are drawn or counted here because they are long. What is saved stays
/// until the app ends. With `-changes` somebody else is always quicker.
enum FixtureFiles {
    private struct Kept { var data: Data, version = 1 }
    private nonisolated(unsafe) static var kept: [String: Kept] = [:]
    private static let lock = NSLock()

    static func answer(to request: URLRequest, _ url: URL) -> (Int, Data, String)? {
        let asked = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String { asked.first { $0.name == name }?.value ?? "" }
        return lock.withLock {
            if url.lastPathComponent == "names" { return (200, json(["root": "/Users/me/code/lantern", "branch": "feat/cart", "names": names, "changed": changed, "is_cut": false]), "names") }
            var path = value("path")
            if path.hasPrefix("/Users/me/code/") { path = path.split(separator: "/").dropFirst(path.contains(".worktrees") ? 6 : 4).joined(separator: "/") }
            // The steps of the made-up sessions have their files in `src`.
            if path.hasPrefix("src/") { path = "web/" + path.dropFirst(4) }
            if !names.contains(path) {
                let ends = names.filter { $0.hasSuffix("/" + path) }
                if ends.count > 1 { return (200, json(["places": ends]) + [10], "") }
                guard let only = ends.first else { return (422, json(["problem": "there is no such file"]), "") }
                path = only
            }
            guard let data = data(path) else { return nil }
            var tag = "v\(kept[path]?.version ?? 1)"
            if request.httpMethod == "PUT" {
                if CommandLine.arguments.contains("-changes"), tag == "v1" { kept[path] = Kept(data: Data(String(decoding: data, as: UTF8.self).replacing("WEEK = 7", with: "WEEK = 14").utf8), version: 2); tag = "v2" }
                guard value("tag") == tag else { return (409, json(["problem": "this file was changed since it was read", "tag": tag]), "") }
                let sent = request.httpBody ?? request.httpBodyStream.map(all) ?? Data()
                kept[path] = Kept(data: sent, version: (kept[path]?.version ?? 1) + 1)
                _ = Fixture.says("saved \(path), \(sent.count) bytes")
                return (200, json(["tag": "v\(kept[path]?.version ?? 1)"]), "")
            }
            if value("tag") == tag { return (304, Data(), "") }
            let isHeld = path.contains(".env") && value("meant").isEmpty, start = min(Int(value("start")) ?? 0, data.count)
            let about: [String: Any] = [
                "path": path, "place": "/Users/me/code/lantern/\(path)", "size": data.count, "changed": Date.now.addingTimeInterval(-5_400).timeIntervalSince1970, "tag": isHeld ? "" : tag,
                "form": data.prefix(8_000).contains(0) || ["pdf", "png"].contains(URL(filePath: path).pathExtension) ? "other" : "text", "is_held": isHeld, "is_writable": !isHeld,
            ]
            return (200, json(about) + [10] + (isHeld ? Data() : data[start..<min(start + 2_000_000, data.count)]), "")
        }
    }

    private static func json(_ value: [String: Any]) -> Data { (try? JSONSerialization.data(withJSONObject: value)) ?? Data() }

    private static func all(_ stream: InputStream) -> Data {
        var data = Data(), part = [UInt8](repeating: 0, count: 65_536)
        stream.open()
        defer { stream.close() }
        while case let count = stream.read(&part, maxLength: part.count), count > 0 { data.append(contentsOf: part[..<count]) }
        return data
    }

    private static let written: [String: String] = {
        guard let file = Bundle.main.url(forResource: "fixtures", withExtension: "json"), let data = try? Data(contentsOf: file), let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return all["files"] as? [String: String] ?? [:]
    }()

    private static let drawn = ["docs/plan.pdf", "docs/cart.png", "data/orders.csv", "web/generated/schema.ts", "web/fonts/figtree.woff2"]
    private static let names = (Array(written.keys) + drawn + (1...140).map { "web/icons/icon-\($0).svg" }).sorted()
    private static let changed = ["web/cart/store.ts": "changed", "web/cart/store.test.ts": "new", "web/storage.ts": "changed", "web/cart/session.ts": "gone", "docs/plan.pdf": "new"]

    private static func data(_ path: String) -> Data? {
        if let known = kept[path] { return known.data }
        if let text = written[path] { return Data(text.utf8) }
        switch path {
        case "data/orders.csv":
            return Data(("order,customer,city,items,total,note\n" + (1...50_000).map { "\(10_000 + $0),Customer \($0 % 977),\(["Lisbon", "Oslo", "Kyoto", "上海"][$0 % 4]),\($0 % 7 + 1),\($0 * 37 % 9_000).\($0 % 10)0,\($0 % 9 == 0 ? "\"gift, wrapped\"" : "")" }.joined(separator: "\n")).utf8)
        case "web/generated/schema.ts":
            return Data((1...20_000).map { $0 % 5 == 1 ? "/** The field number \($0). */" : $0 % 5 == 0 ? "" : "export const field\($0): Field<string> = { name: \"field\($0)\", at: \($0) };" }.joined(separator: "\n").utf8)
        case "web/fonts/figtree.woff2": return Data((0..<48_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        case "docs/plan.pdf": return pages()
        case "docs/cart.png": return FixtureScreen.picture(of: "cart-PAD", width: 1_200)
        default: return Data("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 64 64\"><circle cx=\"32\" cy=\"32\" r=\"26\" fill=\"#3B82C4\"/><path d=\"M20 33l8 8 16-18\" fill=\"none\" stroke=\"#fff\" stroke-width=\"6\" stroke-linecap=\"round\"/></svg>".utf8)
        }
    }

    private static func pages() -> Data {
        let data = NSMutableData()
        var sheet = CGRect(x: 0, y: 0, width: 420, height: 594)
        guard let into = CGDataConsumer(data: data), let page = CGContext(consumer: into, mediaBox: &sheet, nil) else { return Data() }
        for number in 1...12 {
            page.beginPDFPage(nil)
            let words = "The cart, part \(number)\n\n" + String(repeating: "A cart is kept for a week on this device. After that it is thrown away when it is read. ", count: 9)
            let text = NSMutableAttributedString(string: words, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 13, nil)])
            text.addAttribute(NSAttributedString.Key(kCTFontAttributeName as String), value: CTFontCreateWithName("Helvetica-Bold" as CFString, 22, nil), range: NSRange(location: 0, length: 18))
            CTFrameDraw(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(text), CFRange(), CGPath(rect: sheet.insetBy(dx: 44, dy: 52), transform: nil), nil), page)
            page.endPDFPage()
        }
        page.closePDF()
        return data as Data
    }
}
#endif
