import Foundation
import OrionAppCore
import WebKit

/// Owns one compiler per room. A session keeps its original page alive through
/// close, including a save that finishes after the user switches projects.
@MainActor
final class LocalCompiler {
    private(set) var probe: Task<Void, Never>?
    private var supported = false
    private var retryAfter: ContinuousClock.Instant?
    private var current: CompilerPage?
    private var sessions: [String: CompilerPage] = [:]

    func prepare(stream: StreamSnapshot, http: CanvasHTTP) {
        if current?.roomID != stream.roomID { current = nil }
        guard !supported, probe == nil, retryAfter.map({ $0 <= .now }) ?? true,
              let screenID = stream.screens.first(where: { $0.state == .built })?.id else { return }
        let roomID = stream.roomID
        probe = Task { [weak self] in
            let available = await http.supportsScreenVersions(roomID: roomID, screenID: screenID)
            guard let self, !Task.isCancelled else { return }
            supported = available
            retryAfter = available ? nil : .now + .seconds(30)
            probe = nil
        }
    }

    func leaveFrame() {
        current = nil
        probe?.cancel()
        probe = nil
        supported = false
        retryAfter = nil
    }

    func page(for frame: FrameModel, roomID: String) -> CompilerPage? {
        guard supported, UUID(uuidString: roomID) != nil else { return nil }
        if let current, current.roomID == roomID, !current.failed { return current }
        let page = CompilerPage(roomID: roomID, http: frame.liveHTTP) { [weak frame] in
            _ = await frame?.designVersions(roomID: roomID)
        }
        current = page
        return page
    }

    func remember(_ session: String, on page: CompilerPage) { sessions[session] = page }
    func owner(of session: String) -> CompilerPage? { sessions[session] }
    func forget(_ session: String) { sessions.removeValue(forKey: session) }
}

/// Only the bundled bootstrap page gets this bridge. The separate web view
/// displaying generated code cannot use it, and this view cannot load remote content.
@MainActor
final class CompilerPage: NSObject, WKNavigationDelegate {
    let roomID: String
    private let webView: WKWebView
    private var startup: Bool?
    private var waiters: [CheckedContinuation<Bool, Never>] = []
    var failed: Bool { startup == false }

    init(roomID: String, http: CanvasHTTP, onSave: @escaping @MainActor () async -> Void) {
        self.roomID = roomID
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(CompilerAssets(), forURLScheme: "orion-local")
        let bridge = CompilerBridge(roomID: roomID, http: http, onSave: onSave)
        config.userContentController.addScriptMessageHandler(bridge, contentWorld: .page, name: "canvas")
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        guard let url = URL(string: CompilerAssets.index) else { finishStartup(false); return }
        webView.load(URLRequest(url: url))
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if self?.startup == nil { self?.finishStartup(false) }
        }
    }

    private func finishStartup(_ success: Bool) {
        guard !failed else { return }
        startup = success
        for waiter in waiters { waiter.resume(returning: success) }
        waiters.removeAll()
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        navigationAction.request.url?.absoluteString == CompilerAssets.index ? .allow : .cancel
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finishStartup(false) }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) {
        finishStartup(false)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error) {
        finishStartup(false)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        Task {
            guard let runtime = CompilerAssets.runtime,
                  await RuntimeStore.shared.ensure(runtime.hash, fetch: { runtime }),
                  let started = try? await webView.callAsyncJavaScript(
                    "return window.startCanvas(roomID, runtime)",
                    arguments: ["roomID": roomID, "runtime": runtime.js], contentWorld: .page) as? Bool, started else {
                finishStartup(false)
                return
            }
            finishStartup(true)
        }
    }

    func call(_ body: String, arguments: [String: any Sendable]) async -> String? {
        if startup == nil {
            _ = await withCheckedContinuation { waiters.append($0) }
        }
        // Session teardown still has to save when the original open was cancelled.
        guard startup == true else { return nil }
        return try? await webView.callAsyncJavaScript(body, arguments: arguments, contentWorld: .page) as? String
    }
}

@MainActor
private final class CompilerAssets: NSObject, WKURLSchemeHandler {
    static let index = "orion-local://compiler/index.html"
    static let runtime = OrionResource.url("canvas-runtime", extension: "js")
        .flatMap { try? Data(contentsOf: $0) }.flatMap(LiveRuntime.bundled)

    private let html = """
        <!doctype html><html data-astryx-theme="neutral"><head>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src orion-local:; style-src orion-local:; worker-src blob:; base-uri 'none'; form-action 'none'">
        <link rel="stylesheet" href="orion-local://compiler/theme.css">
        <script src="orion-local://compiler/engine.js"></script>
        </head><body></body></html>
        """

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let resource: (Data?, String)
        switch task.request.url?.absoluteString {
        case Self.index: resource = (Data(html.utf8), "text/html")
        case "orion-local://compiler/engine.js": resource = (asset("canvas-engine", "js"), "text/javascript")
        case "orion-local://compiler/theme.css": resource = (asset("canvas-theme", "css"), "text/css")
        default: resource = (nil, "")
        }
        guard let url = task.request.url, let data = resource.0 else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        task.didReceive(URLResponse(url: url, mimeType: resource.1, expectedContentLength: data.count, textEncodingName: "utf-8"))
        task.didReceive(data)
        task.didFinish()
    }

    private func asset(_ name: String, _ ext: String) -> Data? {
        OrionResource.url(name, extension: ext).flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

@MainActor
private final class CompilerBridge: NSObject, WKScriptMessageHandlerWithReply {
    let roomID: String
    let http: CanvasHTTP
    let onSave: @MainActor () async -> Void

    init(roomID: String, http: CanvasHTTP, onSave: @escaping @MainActor () async -> Void) {
        self.roomID = roomID
        self.http = http
        self.onSave = onSave
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.absoluteString == CompilerAssets.index,
              let request = message.body as? [String: Any] else {
            replyHandler(nil, "Invalid compiler request")
            return
        }
        Task {
            let response = await handle(request)
            replyHandler(response, response == nil ? "Canvas request failed" : nil)
        }
    }

    private func handle(_ request: [String: Any]) async -> String? {
        switch request["op"] as? String {
        case "read", "flow":
            guard let ids = request["ids"] as? [String] else { return nil }
            return await http.readLive(roomID: roomID, ids: ids, flow: request["op"] as? String == "flow")
        case "save":
            guard let id = request["screenId"] as? String, UUID(uuidString: id) != nil,
                  let body = request["body"] as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: body),
                  case .reply(let json) = await http.request(roomID: roomID, path: "screens/\(id)/version", body: data)
            else { return nil }
            if case .saved = LiveCloseResult.parse(json) { Task { await onSave() } }
            return json
        default: return nil
        }
    }
}
