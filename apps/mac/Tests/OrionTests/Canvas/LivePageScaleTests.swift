import AppKit
import Testing
import WebKit
@testable import Orion

/// Hosts the live page the way the canvas does: one offscreen window, the CSS page laid out once,
/// and the scale box's frame set to the on-screen box. `swift test` runs this; it needs a window,
/// which the test creates.
@MainActor
struct LivePageScaleTests {
    private static let css = CGSize(width: 390, height: 844)
    private static let page = """
    <!doctype html><html><head><meta charset="utf-8">
    <style>
      html, body { margin: 0; width: 390px; height: 844px; background: #112233; }
      #corner { position: absolute; left: 370px; top: 824px; width: 20px; height: 20px; background: #ff2200; }
    </style></head><body><div id="corner">Pick</div></body></html>
    """

    @Test func theLivePageKeepsItsCSSSizeAndFillsTheBoxAtEveryZoom() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.preferences.minimumFontSize = 0
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.allowsMagnification = false
        let root = LivePageScaleBox(frame: CGRect(origin: .zero, size: Self.css))
        let scale = LivePageScaleBox()
        root.addSubview(scale)
        scale.addSubview(web)
        let window = NSWindow(
            contentRect: CGRect(x: -30_000, y: -30_000, width: Self.css.width, height: Self.css.height),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = root
        window.orderBack(nil)
        defer { window.close() }

        // Size the page before it loads. A zero frame never lays out, so innerWidth stays 0.
        let full = CGRect(origin: .zero, size: Self.css)
        LivePageScale.place(container: scale, webView: web, box: full, zoom: 1)
        let waiter = PageLoadWaiter()
        web.navigationDelegate = waiter
        web.loadHTMLString(Self.page, baseURL: nil)
        let loaded = await waiter.finished(timeout: .seconds(8))
        #expect(loaded)
        try #require(loaded)

        for zoom in [1.0, 0.5, 0.25] {
            let box = CGRect(x: 0, y: 0, width: Self.css.width * zoom, height: Self.css.height * zoom)
            window.setContentSize(box.size)
            root.setFrameSize(box.size)
            LivePageScale.place(container: scale, webView: web, box: box, zoom: zoom)
            scale.layoutSubtreeIfNeeded()
            let width = await number(in: web, script: "window.innerWidth", is: 390)
            let height = await number(in: web, script: "window.innerHeight", is: 844)
            let right = await number(in: web, script: "document.getElementById('corner').getBoundingClientRect().right", is: 390)
            let bottom = await number(in: web, script: "document.getElementById('corner').getBoundingClientRect().bottom", is: 844)
            #expect(width)
            #expect(height)
            #expect(right)
            #expect(bottom)
            #expect(web.pageZoom == 1)
            #expect(web.magnification == 1)
            #expect(abs(web.bounds.width - Self.css.width) < 0.5)
            #expect(abs(web.bounds.height - Self.css.height) < 0.5)
            #expect(abs(scale.frame.width - box.width) < 0.5)
            #expect(abs(scale.frame.height - box.height) < 0.5)
            // The CSS corner and the box corner are the same window point: the page fills the box.
            let fromPage = web.convert(CGPoint(x: Self.css.width, y: Self.css.height), to: nil)
            let fromBox = scale.convert(CGPoint(x: scale.bounds.maxX, y: scale.bounds.maxY), to: nil)
            #expect(abs(fromPage.x - fromBox.x) < 1)
            #expect(abs(fromPage.y - fromBox.y) < 1)
            let affine = scale.layer?.affineTransform() ?? .identity
            // A flipped layer flips the sign of `d`. The magnitude is the one scale, not zoom².
            #expect(abs(abs(affine.a) - zoom) < 0.02)
            #expect(abs(abs(affine.d) - zoom) < 0.02)

            let shot = WKSnapshotConfiguration()
            shot.rect = web.bounds
            shot.afterScreenUpdates = true
            let image = try await web.takeSnapshot(configuration: shot)
            // The picture is the CSS page, or that page drawn into the box. A zoom² crop is smaller
            // than the box and fails this.
            #expect(image.size.width + 2 >= box.width)
            #expect(image.size.height + 2 >= box.height)
        }
    }

    /// Polls until `script` is within half a point of `target`, so a layout that hasn't caught up yet can.
    private func number(in web: WKWebView, script: String, is target: Double) async -> Bool {
        for _ in 0..<30 {
            if let value = await read(script, in: web), abs(value - target) < 0.5 {
                return true
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    private func read(_ script: String, in web: WKWebView) async -> Double? {
        guard let value = try? await web.evaluateJavaScript(script) else { return nil }
        if let number = value as? Double { return number }
        if let number = value as? Int { return Double(number) }
        if let number = value as? NSNumber { return number.doubleValue }
        return nil
    }
}

@MainActor
private final class PageLoadWaiter: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Bool, Never>?
    private var result: Bool?

    func finished(timeout: Duration) async -> Bool {
        if let result { return result }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.resume(false)
            }
        }
    }

    private func resume(_ value: Bool) {
        guard result == nil else { return }
        result = value
        continuation?.resume(returning: value)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { resume(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { resume(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { resume(false) }
}
