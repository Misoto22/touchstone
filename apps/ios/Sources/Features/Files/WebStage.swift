import SwiftUI
import WebKit

/// A page that somebody wrote, or a drawing. It is shown in a room of its own: nothing of it runs unless its owner says so, it reaches no
/// network in any case, and it belongs to no address, so that it can ask the service for nothing. What lies beside it comes through this app.
struct WebStage: View {
    var key: FileKey
    /// Nil: as it is on the machine.
    var words: String?
    /// It is a picture, and stands in the middle.
    var isDrawing = false
    var runs: Bool
    /// Of a drawing that is here already.
    var data: Data?
    @State private var room = WebRoom()
    @State private var asked: URL?
    @Environment(\.way) private var way
    @Environment(\.openURL) private var openURL
    @Environment(AppModel.self) private var app

    var body: some View {
        Hosted(make: { room.view }) { _ in
            room.client = app.client
            room.show(.init(key: key, body: words.map { Data($0.utf8) } ?? data, isDrawing: isDrawing, runs: runs))
            room.lead = lead
        }
        .confirms(Text("Open this address?"), isPresented: Binding { asked != nil } set: { if !$0 { asked = nil } }, note: Text(verbatim: asked?.absoluteString ?? "")) {
            Button("Open") { if let asked { openURL(asked) }; asked = nil }
        }
    }

    private func lead(_ url: URL) {
        if let path = fileAddress(address: url.absoluteString) { app.open(FileKey(of: key.of, path: path), from: way) }
        // A script can press a link too, and an address can carry what the page knows.
        else if ["http", "https", "mailto"].contains(url.scheme) { if runs { asked = url } else { openURL(url) } }
    }
}

@MainActor
final class WebRoom: NSObject, WKURLSchemeHandler, WKNavigationDelegate {
    struct Shown: Equatable {
        var key: FileKey
        var body: Data?
        var isDrawing: Bool
        var runs: Bool
    }

    let view: WKWebView
    var client: Client?
    var lead: (URL) -> Void = { _ in }
    private var shown: Shown?
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var isReady: Task<Bool, Never>?
    private var loading: Task<Void, Never>?

    override init() {
        let configuration = WKWebViewConfiguration()
        // Nothing of one page is there for the next.
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        // The one way out that no policy of a page speaks of.
        configuration.userContentController.addUserScript(WKUserScript(source: "for (const name of ['RTCPeerConnection', 'webkitRTCPeerConnection', 'RTCDataChannel']) { try { delete window[name]; Object.defineProperty(window, name, { value: undefined }) } catch {} }", injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let handler = Passing()
        configuration.setURLSchemeHandler(handler, forURLScheme: filePolicy(runs: false).scheme)
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        handler.room = self
        view.navigationDelegate = self
        view.allowsLinkPreview = false
        view.accessibilityName("page of a file")
        isReady = Task { [view] in
            guard let rules = await Self.rules() else { return false }
            view.configuration.userContentController.add(rules)
            return true
        }
    }

    /// WebKit holds on to the one that answers, and that one must not hold on to the page.
    private final class Passing: NSObject, WKURLSchemeHandler {
        weak var room: WebRoom?
        func webView(_ view: WKWebView, start task: any WKURLSchemeTask) { if let room { room.webView(view, start: task) } else { task.didFailWithError(URLError(.cancelled)) } }
        func webView(_ view: WKWebView, stop task: any WKURLSchemeTask) { room?.webView(view, stop: task) }
    }

    /// What its policy says already, said once more to WebKit itself.
    private static func rules() async -> WKContentRuleList? {
        let all = ["^https?:", "^wss?:", "^ftp:", "^file:"].map { #"{"trigger": {"url-filter": "\#($0)"}, "action": {"type": "block"}}"# }.joined(separator: ",")
        return try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "files", encodedContentRuleList: "[\(all)]")
    }

    func show(_ next: Shown) {
        guard next != shown else { return }
        let isSame = next.key == shown?.key && next.runs == shown?.runs
        shown = next
        loading?.cancel()
        loading = Task {
            // Without the second lock nothing runs.
            guard await isReady?.value == true || !next.runs, !Task.isCancelled, let address = Self.address(next.key.path, in: "page") else { return }
            if isSame, view.url != nil { view.reload() } else { view.load(URLRequest(url: address)) }
        }
    }

    private static func address(_ path: String, in room: String) -> URL? {
        var parts = URLComponents()
        (parts.scheme, parts.host, parts.path) = (filePolicy(runs: false).scheme, room, "/" + path)
        return parts.url
    }

    // MARK: what the page asks for

    func webView(_: WKWebView, start task: any WKURLSchemeTask) {
        let id = ObjectIdentifier(task)
        tasks[id] = Task {
            let answer = await answer(task.request)
            guard !Task.isCancelled, tasks.removeValue(forKey: id) != nil else { return }
            guard let (data, kind) = answer, let url = task.request.url, let shown,
                let head = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                    "Content-Type": kind, "Content-Security-Policy": filePolicy(runs: shown.runs && !shown.isDrawing).policy, "X-Content-Type-Options": "nosniff", "Referrer-Policy": "no-referrer", "Cache-Control": "no-store",
                    // A page that belongs to no address may have fonts only from who says that anybody may.
                    "Access-Control-Allow-Origin": "*",
                ])
            else { return task.didFailWithError(URLError(.resourceUnavailable)) }
            task.didReceive(head)
            task.didReceive(data)
            task.didFinish()
        }
    }

    func webView(_: WKWebView, stop task: any WKURLSchemeTask) { tasks.removeValue(forKey: ObjectIdentifier(task))?.cancel() }

    private func answer(_ request: URLRequest) async -> (Data, String)? {
        guard let shown, let url = request.url, let path = fileAddress(address: url.absoluteString) else { return nil }
        let isItself = path == shown.key.path
        if isItself, url.host() == "page" {
            if shown.isDrawing { return (Data(Self.frame(for: path).utf8), "text/html; charset=utf-8") }
            if let body = shown.body { return (body, "text/html; charset=utf-8") }
        }
        guard let kind = fileMedia(path: path, runs: shown.runs) else { return nil }
        if isItself, let body = shown.body { return (body, kind) }
        return try? await client?.whole(path, of: shown.key.of).map { ($0, kind) }
    }

    /// On light ground also in the dark, since most are drawn for paper.
    private static func frame(for path: String) -> String {
        let address = address(path, in: "it")?.absoluteString.replacing("&", with: "&amp;").replacing("\"", with: "&quot;") ?? ""
        return """
            <!doctype html><meta name="viewport" content="width=device-width"><style>
            html, body { margin: 0; height: 100%; background: #fff }
            body { display: grid; place-items: center; box-sizing: border-box; padding: 24px }
            img { max-width: 100%; max-height: calc(100vh - 48px); min-width: min(240px, 100%); object-fit: contain }
            </style><img alt="" src="\(address)">
            """
    }

    // MARK: where it wants to go

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        preferences.allowsContentJavaScript = shown?.runs == true && shown?.isDrawing == false
        guard let url = action.request.url, let shown else { return (.cancel, preferences) }
        let own = Self.address(shown.key.path, in: "page")
        func plain(_ url: URL?) -> String? { url?.absoluteString.split(separator: "#", maxSplits: 1).first.map(String.init) }
        // Itself, and a place in it.
        if plain(url) == plain(own), action.targetFrame?.isMainFrame == true { return (.allow, preferences) }
        if action.navigationType == .linkActivated { lead(url) }
        return (.cancel, preferences)
    }
}
