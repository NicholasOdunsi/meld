import OrionAppCore
import SwiftUI
import WebKit

/// A separate, local browser surface. The hosted Canvas and its native bridge
/// stay mounted behind it, with their own session and navigation.
struct CanvasLivePreview: NSViewRepresentable {
    let url: URL
    let editing: Bool
    let textEditable: Bool
    let resizable: Bool
    let onMessage: @MainActor (PreviewMessage) -> Void

    func makeCoordinator() -> Navigation {
        Navigation(origin: url, editing: editing, textEditable: textEditable, resizable: resizable, onMessage: onMessage)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let coordinator = context.coordinator
        if let script = PreviewEditResources.overlayScript {
            // Bind the native receiver before page scripts run. The token stays in the
            // overlay's closure so page scripts cannot post edits directly to the handler.
            let source = """
                (() => {
                    const native = window.webkit.messageHandlers.orionPreview;
                    const send = native.postMessage.bind(native);
                    const orionPostPreviewMessage = message => send({ nonce: "\(coordinator.nonce)", message });
                    \(script)
                })();
                """
            configuration.userContentController.addUserScript(
                WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            configuration.userContentController.add(coordinator, name: "orionPreview")
        }
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = coordinator
        coordinator.webView = view
        view.load(URLRequest(url: url))
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.webView = view
        coordinator.onMessage = onMessage
        let changed = coordinator.editing != editing || coordinator.textEditable != textEditable || coordinator.resizable != resizable
        coordinator.editing = editing
        coordinator.textEditable = textEditable
        coordinator.resizable = resizable
        coordinator.noteEditing()
        if changed { coordinator.syncOverlay(in: view) }
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Navigation) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "orionPreview")
        coordinator.detach()
    }

    @MainActor
    final class Navigation: NSObject, WKNavigationDelegate, WKScriptMessageHandler, PreviewPageControlling {
        let origin: URL
        let nonce = UUID().uuidString
        var editing: Bool
        var textEditable: Bool
        var resizable: Bool
        var onMessage: @MainActor (PreviewMessage) -> Void
        weak var webView: WKWebView?

        init(origin: URL, editing: Bool, textEditable: Bool, resizable: Bool,
             onMessage: @escaping @MainActor (PreviewMessage) -> Void) {
            self.origin = origin
            self.editing = editing
            self.textEditable = textEditable
            self.resizable = resizable
            self.onMessage = onMessage
        }

        func detach() {
            resign()
            webView = nil
        }

        /// Keeps the first editing page when several previews are on screen. A pick replaces it.
        func noteEditing() {
            if editing {
                if PreviewPageRegistry.current == nil { PreviewPageRegistry.current = self }
            } else {
                resign()
            }
        }

        func tree() async -> [LayerNode] {
            guard let json = await evaluate("JSON.stringify(window.__orionPreviewEdit?.tree() ?? [])") as? String,
                  let data = json.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) else { return [] }
            return LayerTree.decode(object)
        }

        func selectPath(_ path: [Int]) async -> Bool {
            guard Self.scriptable(path) else { return false }
            return Self.isTrue(await evaluate("Boolean(window.__orionPreviewEdit?.selectPath(\(Self.literal(path))))"))
        }

        func highlightPath(_ path: [Int]?) async {
            if let path, !Self.scriptable(path) { return }
            _ = await evaluate("window.__orionPreviewEdit?.highlightPath(\(Self.literal(path)))")
        }

        func reselect() async {
            _ = await evaluate("window.__orionPreviewEdit?.reselect()")
        }

        /// Reloads this web view. History uses it after a restore so the page matches the files.
        func reload() {
            webView?.reload()
        }

        /// Loads `route` in this web view. `:param` and `*` segments are replaced first.
        func open(route: String, values: [String: String]) {
            let filled = PageRoute.fill(route, values)
            guard let destination = PageRoute.url(base: origin, route: filled), let webView,
                  destination.scheme == origin.scheme, destination.host == origin.host,
                  destination.port == origin.port else { return }
            webView.load(URLRequest(url: destination))
        }

        func syncOverlay(in webView: WKWebView) {
            webView.evaluateJavaScript("""
                window.__orionPreviewEdit?.setEnabled(\(editing));
                window.__orionPreviewEdit?.setSelectionInfo({ textEditable: \(textEditable), resizable: \(resizable) });
                """, completionHandler: nil)
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            let page = message.frameInfo.securityOrigin
            guard editing, message.frameInfo.isMainFrame, page.protocol == origin.scheme,
                  page.host == origin.host, page.port == origin.port,
                  let envelope = message.body as? [String: Any], envelope["nonce"] as? String == nonce,
                  let body = envelope["message"], let decoded = PreviewMessage(body: body) else { return }
            PreviewPageRegistry.current = self
            onMessage(decoded)
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            if editing { onMessage(.cleared) }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            syncOverlay(in: webView)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let destination = navigationAction.request.url,
                  destination.scheme == origin.scheme,
                  destination.host == origin.host,
                  destination.port == origin.port else { return .cancel }
            return .allow
        }

        private func evaluate(_ script: String) async -> Any? {
            guard let webView else { return nil }
            return try? await webView.evaluateJavaScript(script)
        }

        private func resign() {
            guard let current = PreviewPageRegistry.current as? Navigation, current === self else { return }
            PreviewPageRegistry.current = nil
        }

        private static func scriptable(_ path: [Int]) -> Bool {
            path.count <= 32 && path.allSatisfy { $0 >= 0 && $0 < 10_000 }
        }

        private static func literal(_ path: [Int]?) -> String {
            guard let path else { return "null" }
            return "[" + path.map(String.init).joined(separator: ",") + "]"
        }

        private static func isTrue(_ value: Any?) -> Bool {
            if let flag = value as? Bool { return flag }
            if let number = value as? NSNumber { return number.boolValue }
            return false
        }
    }
}

/// What Layers, Pages and `PreviewEditor` call on the preview page.
@MainActor
protocol PreviewPageControlling: AnyObject {
    func tree() async -> [LayerNode]
    func selectPath(_ path: [Int]) async -> Bool
    func highlightPath(_ path: [Int]?) async
    func reselect() async
    func open(route: String, values: [String: String])
    func reload()
}

/// The preview the owner is editing. A pick from that page replaces whichever view registered first.
@MainActor
enum PreviewPageRegistry {
    static weak var current: (any PreviewPageControlling)?
}
