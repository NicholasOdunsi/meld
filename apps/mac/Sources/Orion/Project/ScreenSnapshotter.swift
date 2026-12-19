import AppKit
import OrionAppCore
import WebKit

@MainActor
enum ScreenSnapshotter {
    /// `growsTo` lets a page taller than `size` be captured whole, up to that height.
    static func render(html: String, size: CGSize, growsTo maxHeight: CGFloat? = nil) async -> NSImage? {
        let configuration = WKWebViewConfiguration()
        configuration.preferences.minimumFontSize = 0
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: configuration)
        let window = NSWindow(contentRect: CGRect(x: -30_000, y: -30_000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        // We own the window through ARC: close() must not also release it (default is true for code-made windows).
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }

        let waiter = LoadWaiter()
        view.navigationDelegate = waiter
        view.loadHTMLString(html, baseURL: nil)
        guard await waiter.finished(timeout: .seconds(10)) else { return nil }
        // Let fonts and layout settle after the load event before the picture is taken.
        try? await Task.sleep(for: .milliseconds(300))
        var size = size
        if let maxHeight, maxHeight > size.height,
           let measured = try? await view.evaluateJavaScript("document.documentElement.scrollHeight") as? Double {
            size.height = min(max(size.height, CGFloat(measured)), maxHeight)
            window.setContentSize(size)
            view.frame = CGRect(origin: .zero, size: size)
            try? await Task.sleep(for: .milliseconds(200))
        }
        let snapshot = WKSnapshotConfiguration()
        snapshot.rect = CGRect(origin: .zero, size: size)
        return try? await view.takeSnapshot(configuration: snapshot)
    }
}

extension ScreenSnapshotter {
    /// A picture of a running page. The page's scripts run, so a React or pasted screen shows what
    /// it draws, not its source. Waits for the page's own `ready` message, then lets it settle.
    static func renderLive(document: String, size: CGSize) async -> NSImage? {
        await withLivePage(document: document, size: size) { view in
            let snapshot = WKSnapshotConfiguration()
            snapshot.rect = CGRect(origin: .zero, size: size)
            return try? await view.takeSnapshot(configuration: snapshot)
        }
    }

    static func withLivePage<T>(document: String, size: CGSize,
                                read: @MainActor (WKWebView) async -> T?) async -> T? {
        let ready = LiveReadyHandler()
        let configuration = WKWebViewConfiguration()
        configuration.preferences.minimumFontSize = 0
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.userContentController.addUserScript(
            WKUserScript(source: LiveScreenView.bridgeSource, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.userContentController.add(ready, name: "orionLive")
        let view = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: configuration)
        let window = NSWindow(contentRect: CGRect(x: -30_000, y: -30_000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        defer {
            configuration.userContentController.removeScriptMessageHandler(forName: "orionLive")
            window.close()
        }

        let waiter = LoadWaiter()
        view.navigationDelegate = waiter
        view.loadHTMLString(document, baseURL: nil)
        guard await waiter.finished(timeout: .seconds(10)) else { return nil }
        await ready.wait(timeout: .seconds(3))
        try? await Task.sleep(for: .milliseconds(400))
        return await read(view)
    }
}

extension ScreenSnapshotter {
    /// A picture of a running site page (a GitHub flow card that isn't live). Loads `url` in an
    /// offscreen window at `size`, waits for the load plus `settle`, then takes the picture.
    static func renderSite(url: URL, size: CGSize, settle: Duration = .milliseconds(800)) async -> NSImage? {
        let configuration = WKWebViewConfiguration()
        configuration.preferences.minimumFontSize = 0
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: configuration)
        let window = NSWindow(contentRect: CGRect(x: -30_000, y: -30_000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }

        let waiter = LoadWaiter()
        view.navigationDelegate = waiter
        view.load(URLRequest(url: url))
        guard await waiter.finished(timeout: .seconds(15)) else { return nil }
        try? await Task.sleep(for: settle)
        let snapshot = WKSnapshotConfiguration()
        snapshot.rect = CGRect(origin: .zero, size: size)
        return try? await view.takeSnapshot(configuration: snapshot)
    }
}

@MainActor
private final class LiveReadyHandler: NSObject, WKScriptMessageHandler {
    private var isReady = false
    private var continuation: CheckedContinuation<Void, Never>?

    func wait(timeout: Duration) async {
        if isReady { return }
        let timer = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.finish()
        }
        await withCheckedContinuation { continuation in self.continuation = continuation }
        timer.cancel()
    }

    private func finish() {
        isReady = true
        continuation?.resume()
        continuation = nil
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard LiveFrameMessage(body: message.body) == .ready else { return }
        finish()
    }
}

@MainActor
private final class LoadWaiter: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Bool, Never>?
    private var result: Bool?
    private var timeoutTask: Task<Void, Never>?

    func finished(timeout: Duration) async -> Bool {
        if let result { return result }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                self?.resume(false)
            }
        }
    }

    private func resume(_ value: Bool) {
        guard result == nil else { return }
        timeoutTask?.cancel()
        result = value
        continuation?.resume(returning: value)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { resume(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { resume(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { resume(false) }
}
