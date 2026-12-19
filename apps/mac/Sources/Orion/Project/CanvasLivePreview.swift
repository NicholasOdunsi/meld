import OrionAppCore
import SwiftUI
import WebKit

/// A separate, local browser surface. The hosted Canvas and its native bridge
/// stay mounted behind it, with their own session and navigation.
struct CanvasLivePreview: NSViewRepresentable {
    struct CircleAnchor: Equatable {
        var elementID: String
        var taskID: String?
        var closesStarPreview: Bool
        var frame: CGRect
        var cssZoom: Double
        var snapshotScale: Double
        var active: Bool
    }

    /// Ask the page to go to `path`. A new request (new `id`) moves it even to the same path again.
    struct PathRequest: Equatable {
        let path: String
        let id = UUID()
    }

    let url: URL
    let editing: Bool
    let textEditable: Bool
    let resizable: Bool
    var circle: CircleAnchor? = nil
    /// Where the page opens, relative to `url` (flow cards open a page's sample path).
    var initialPath: String? = nil
    var pathRequest: PathRequest? = nil
    /// The page's path after every navigation, client-side ones included.
    var onPath: (@MainActor (String) -> Void)? = nil
    let onMessage: @MainActor (PreviewMessage) -> Void

    func makeCoordinator() -> Navigation {
        Navigation(origin: url, editing: editing, textEditable: textEditable, resizable: resizable,
                   circle: circle, onMessage: onMessage)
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
        coordinator.onPath = onPath
        coordinator.lastPathRequestID = pathRequest?.id
        coordinator.pathObservation = view.observe(\.url, options: [.new]) { [weak coordinator] view, _ in
            MainActor.assumeIsolated {
                guard let path = view.url?.path(percentEncoded: false), !path.isEmpty else { return }
                coordinator?.onPath?(path)
            }
        }
        let start = initialPath.flatMap { PageRoute.url(base: url, route: $0) } ?? url
        view.load(URLRequest(url: start))
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.webView = view
        coordinator.onMessage = onMessage
        coordinator.onPath = onPath
        if let pathRequest, pathRequest.id != coordinator.lastPathRequestID {
            coordinator.lastPathRequestID = pathRequest.id
            coordinator.open(route: pathRequest.path, values: [:])
        }
        let changed = coordinator.editing != editing || coordinator.textEditable != textEditable || coordinator.resizable != resizable
        coordinator.editing = editing
        coordinator.textEditable = textEditable
        coordinator.resizable = resizable
        coordinator.circle = circle
        coordinator.noteEditing()
        coordinator.syncCircle(in: view)
        if changed { coordinator.syncOverlay(in: view) }
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Navigation) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "orionPreview")
        coordinator.pathObservation?.invalidate()
        coordinator.pathObservation = nil
        coordinator.detach()
    }

    @MainActor
    final class Navigation: NSObject, WKNavigationDelegate, WKScriptMessageHandler, PreviewPageControlling {
        let origin: URL
        let nonce = UUID().uuidString
        var editing: Bool
        var textEditable: Bool
        var resizable: Bool
        var circle: CircleAnchor?
        var onMessage: @MainActor (PreviewMessage) -> Void
        var onPath: (@MainActor (String) -> Void)?
        var lastPathRequestID: UUID?
        var pathObservation: NSKeyValueObservation?
        weak var webView: WKWebView?

        init(origin: URL, editing: Bool, textEditable: Bool, resizable: Bool, circle: CircleAnchor?,
             onMessage: @escaping @MainActor (PreviewMessage) -> Void) {
            self.origin = origin
            self.editing = editing
            self.textEditable = textEditable
            self.resizable = resizable
            self.circle = circle
            self.onMessage = onMessage
        }

        func detach() {
            if let webView { CanvasCirclePages.remove(webView) }
            resign()
            webView = nil
        }

        func syncCircle(in webView: WKWebView) {
            guard let circle else {
                CanvasCirclePages.remove(webView)
                return
            }
            CanvasCirclePages.update(
                webView, elementID: circle.elementID, taskID: circle.taskID,
                closesStarPreview: circle.closesStarPreview, frame: circle.frame,
                cssZoom: circle.cssZoom, snapshotScale: circle.snapshotScale, active: circle.active
            )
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

/// Live screens and build previews on the native board, measured in canvas view points.
@MainActor
enum CanvasCirclePages {
    final class Page {
        weak var webView: WKWebView?
        var elementID = ""
        var taskID: String?
        var closesStarPreview = false
        var frame: CGRect = .zero
        var cssZoom = 1.0
        var snapshotScale = 1.0
        var active = false
    }

    struct Hit {
        let webView: WKWebView
        let elementID: String
        let taskID: String?
        let closesStarPreview: Bool
        let frame: CGRect
        let cssZoom: Double
        let snapshotScale: Double
    }

    private static var pages: [ObjectIdentifier: Page] = [:]

    static func update(
        _ webView: WKWebView, elementID: String, taskID: String?, closesStarPreview: Bool,
        frame: CGRect, cssZoom: Double, snapshotScale: Double, active: Bool
    ) {
        let page = pages[ObjectIdentifier(webView)] ?? Page()
        page.webView = webView
        page.elementID = elementID
        page.taskID = taskID
        page.closesStarPreview = closesStarPreview
        page.frame = frame
        page.cssZoom = cssZoom
        page.snapshotScale = snapshotScale
        page.active = active
        pages[ObjectIdentifier(webView)] = page
    }

    static func remove(_ webView: WKWebView) {
        pages.removeValue(forKey: ObjectIdentifier(webView))
    }

    static func activePage(id: String) -> Page? {
        pages.values.first { $0.active && $0.elementID == id && $0.webView != nil }
    }

    static func hit(at point: CGPoint) -> Hit? {
        pages = pages.filter { $0.value.webView != nil }
        var best: Page?
        var bestArea = Double.greatestFiniteMagnitude
        for page in pages.values {
            let area = Double(page.frame.width) * Double(page.frame.height)
            guard page.active, page.webView != nil, area > 1, area < bestArea,
                  page.frame.width.isFinite, page.frame.height.isFinite,
                  contains(point, page.frame) else { continue }
            best = page
            bestArea = area
        }
        guard let best, let webView = best.webView else { return nil }
        return Hit(
            webView: webView, elementID: best.elementID, taskID: best.taskID,
            closesStarPreview: best.closesStarPreview, frame: best.frame,
            cssZoom: best.cssZoom, snapshotScale: best.snapshotScale
        )
    }

    private static func contains(_ point: CGPoint, _ rect: CGRect) -> Bool {
        point.x >= rect.minX && point.x <= rect.maxX && point.y >= rect.minY && point.y <= rect.maxY
    }
}
