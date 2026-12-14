import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI
import WebKit

/// One scale for a live page: the web view lays out at its CSS size, and its container's frame is
/// the on-screen box while its bounds stay the CSS size. AppKit's frame/bounds ratio is the only
/// scale. Page zoom, magnification, and a bounds change on the web view itself are a second scale,
/// which draws the page at zoom² in the corner of the card.
@MainActor
enum LivePageScale {
    static func place(container: NSView, webView: WKWebView, box: CGRect, zoom: Double) {
        let css = LiveZoomPresentation.layoutSize(visual: box.size, zoom: zoom)
        let safe = CGSize(
            width: css.width.isFinite ? max(css.width, 1) : 1,
            height: css.height.isFinite ? max(css.height, 1) : 1)
        container.wantsLayer = true
        container.layer?.masksToBounds = true
        container.frame = box
        container.bounds = CGRect(origin: .zero, size: safe)
        if webView.pageZoom != 1 { webView.pageZoom = 1 }
        if webView.magnification != 1 { webView.magnification = 1 }
        webView.frame = CGRect(origin: .zero, size: safe)
        // A bounds size that differs from the frame is a second scale. Keep them equal.
        if webView.bounds.size != safe {
            webView.bounds = CGRect(origin: .zero, size: safe)
        }
    }
}

/// The live screen's page, placed over its frame. The root view covers the board and only accepts
/// clicks inside the frame, so the rest of the board still receives them.
struct LiveScreenView: NSViewRepresentable {
    var document: String
    var loadID: Int
    var zoom: CGFloat
    var commands: [LiveHostCommand]
    var box: CGRect
    var state: LiveScreenSession.State
    /// False while the sleeping picture should stay in front: the page is loaded but hasn't painted yet.
    var showsPage = true
    var focus: NSColor
    var session: LiveScreenSession
    /// Board resize handles over the page. Pointer and clicks pass through them to the board.
    var passThrough: [CGRect] = []
    /// False while a hop is in flight: clicks on the page are swallowed, so the board doesn't take them.
    var interactive = true
    /// A hop that failed. Shown on the page that stayed up.
    var notice = ""
    /// A wheel or pinch over the page. Return true when the canvas took it, so the page doesn't.
    var forwardWheel: ((NSEvent, CGPoint) -> Bool)?
    /// A double-click that reached the page while it isn't being used. Plays, the same as ▶.
    var onDoubleClick: (() -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> LiveScreenContainer {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(RuntimeSchemeHandler(store: session.runtimes), forURLScheme: RuntimeSchemeHandler.scheme)
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        let script = WKUserScript(source: Self.bridgeSource, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        configuration.userContentController.addUserScript(script)
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.layoutLockSource, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        configuration.preferences.minimumFontSize = 0
        if let overlay = Self.overlaySource {
            configuration.userContentController.addUserScript(
                WKUserScript(source: overlay, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        configuration.userContentController.add(context.coordinator, name: "orionLive")
        let webView = LivePageWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = false
        webView.shadow = nil
        return LiveScreenContainer(webView: webView)
    }

    func updateNSView(_ view: LiveScreenContainer, context: Context) {
        let coordinator = context.coordinator
        coordinator.session = session
        coordinator.container = view
        LiveScreenRegistry.current = session
        coordinator.visualBox = box
        coordinator.showsPage = showsPage && !document.isEmpty
        view.webView.isHidden = document.isEmpty
        view.webView.playing = session.usingIt
        view.webView.onDoubleClick = onDoubleClick
        view.playing = session.usingIt
        let now = Date().timeIntervalSinceReferenceDate
        let wasLive = coordinator.presentation.mode == .live
        let zoomMoved = coordinator.presentation.note(zoom: Double(zoom), at: now)
        if zoomMoved, wasLive { coordinator.captureStill() }
        if zoomMoved { coordinator.armSettle() }
        coordinator.apply(to: view)
        if coordinator.stillOwner !== session {
            coordinator.stillOwner = session
            session.stillProvider = { [weak webView = view.webView] in
                guard let webView else { return nil }
                let copy = try? await webView.evaluateJavaScript("window.__orionSnapshot ? window.__orionSnapshot() : null")
                return copy as? String
            }
        }
        view.outline.frame = box
        view.outline.layer?.borderColor = focus.cgColor
        view.outline.isHidden = state != .live && state != .stuck

        let loading = coordinator.loadID != loadID
        if loading {
            coordinator.loadID = loadID
            coordinator.lastCommandID = commands.map(\.id).max() ?? 0
            coordinator.navigation = document.isEmpty ? nil : view.webView.loadHTMLString(document, baseURL: nil)
        }

        let signature = "\(Self.describe(state))|\(document.isEmpty)|\(notice)"
        if coordinator.signature != signature {
            coordinator.signature = signature
            view.install(session: session, state: state, notice: notice)
        }
        view.webView.onWheel = forwardWheel
        view.interactive = interactive
        var hot = [CGRect]()
        if !document.isEmpty { hot.append(box) }
        if let error = view.error, !error.isHidden {
            error.layoutSubtreeIfNeeded()
            let size = error.fittingSize
            error.frame = CGRect(x: box.midX - size.width / 2, y: box.minY - OrionSpacing.xs - size.height, width: size.width, height: size.height)
        }
        view.stopped?.frame = box
        view.hotRects = hot
        view.passThrough = passThrough
        CanvasCirclePages.update(
            view.webView, elementID: session.elementID, taskID: nil, closesStarPreview: false,
            frame: box, cssZoom: Double(zoom), snapshotScale: Double(zoom),
            active: !document.isEmpty && !view.webView.isHidden
        )

        guard !loading else { return }
        for command in commands where command.id > coordinator.lastCommandID {
            coordinator.lastCommandID = command.id
            guard let script = Self.script(command) else { continue }
            view.webView.evaluateJavaScript(script, completionHandler: nil)
        }
    }

    static func dismantleNSView(_ view: LiveScreenContainer, coordinator: Coordinator) {
        if LiveScreenRegistry.current === coordinator.session {
            LiveScreenRegistry.current = nil
        }
        coordinator.session?.stillProvider = nil
        CanvasCirclePages.remove(view.webView)
        view.webView.configuration.userContentController.removeScriptMessageHandler(forName: "orionLive")
        view.webView.navigationDelegate = nil
        view.webView.uiDelegate = nil
    }

    private static func describe(_ state: LiveScreenSession.State) -> String {
        switch state {
        case .opening: "opening"
        case .live: "live"
        case .stuck: "stuck"
        case .failed(let message): "failed:\(message)"
        }
    }

    private static func script(_ command: LiveHostCommand) -> String? {
        let payload: [String: Any]
        switch command.action {
        case .pickMode(let enabled, let epoch):
            payload = ["source": "orion-host", "type": "pick-mode", "enabled": enabled, "epoch": epoch]
        case .selectElement(let src, let epoch):
            payload = ["source": "orion-host", "type": "select-element", "src": src, "epoch": epoch]
        case .flowGo(let target):
            payload = ["source": "orion-host", "type": "flow-go", "boardScreenId": target]
        case .flowBack(let target):
            payload = ["source": "orion-host", "type": "flow-back", "boardScreenId": target]
        case .flowUpdate(let id, let html):
            payload = ["source": "orion-host", "type": "flow-update", "boardScreenId": id, "document": html]
        case .clearSelection:
            payload = ["source": "orion-host", "type": "clear-selection"]
        }
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return "window.postMessage(\(json), '*')"
    }

    /// The build-preview overlay, with picking left off, so a circle can ask `elementsIn`.
    static let overlaySource: String? = {
        guard let script = PreviewEditResources.overlayScript else { return nil }
        return "(() => {\nconst orionPostPreviewMessage = () => {};\n" + script
            + ";\nwindow.__orionPreviewEdit?.setEnabled(false);\n})();\n"
    }()

    /// Stops WebKit from enlarging text to a minimum size, which would wrap lines the layout didn't,
    /// and from selecting a word when a double-click was meant to play the screen. Hides the desktop
    /// scrollbar: a phone screen has none, and its width would narrow the page and wrap buttons.
    static let layoutLockSource = """
    (() => {
      const style = document.createElement('style');
      style.textContent = 'html{-webkit-text-size-adjust:100% !important;text-size-adjust:100% !important;-webkit-user-select:none;user-select:none;scrollbar-width:none;}::-webkit-scrollbar{display:none;width:0;height:0;}';
      const add = () => document.documentElement && document.documentElement.appendChild(style);
      if (document.documentElement) add();
      else document.addEventListener('DOMContentLoaded', add);
    })();
    """

    /// Forwards `orion-frame` messages into the native session. Installed before the page's own scripts.
    static let bridgeSource = """
    window.addEventListener('error', (event) => {
      const missing = event.target instanceof HTMLScriptElement && event.target.src.startsWith('orion-runtime:');
      if (missing || (event instanceof ErrorEvent && !window.__orionReport && document.querySelector('script[src^="orion-runtime:"]'))) {
        window.parent.postMessage({source:'orion-frame', type:'error', message:'Runtime unavailable'}, '*');
      }
    }, true);
    if (window === window.top) window.addEventListener('message', (event) => {
      const data = event.data;
      if (event.source === window && data && data.source === 'orion-frame') window.webkit.messageHandlers.orionLive.postMessage(data);
    });
    """

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        weak var session: LiveScreenSession?
        weak var stillOwner: LiveScreenSession?
        weak var container: LiveScreenContainer?
        var navigation: WKNavigation?
        var loadID = 0
        var lastCommandID = 0
        var signature = ""
        var visualBox: CGRect = .zero
        var showsPage = true
        var presentation = LiveZoomPresentation()
        private var settleToken = 0
        /// Nil until the page has been told whether text may be selected. Reset after each load,
        /// because the document's own stylesheet turns selection off again.
        private var textSelectionPlaying: Bool?

        /// Puts the page at its CSS size, scaled to `visualBox`, or leaves a still in front while zoom is moving.
        func apply(to view: LiveScreenContainer) {
            let box = visualBox
            switch presentation.mode {
            case .snapshot:
                view.still.frame = box
                view.still.isHidden = view.still.image == nil
                view.webView.alphaValue = 0
            case .live:
                LivePageScale.place(container: view.scaleBox, webView: view.webView, box: box, zoom: presentation.zoom)
                view.webView.alphaValue = showsPage ? 1 : 0
                view.still.isHidden = true
                syncTextSelection(playing: view.playing, webView: view.webView)
            }
        }

        /// Playing may select text. Anything else keeps the double-click from highlighting a word
        /// if it reaches the page before the canvas takes it.
        private func syncTextSelection(playing: Bool, webView: WKWebView) {
            guard textSelectionPlaying != playing else { return }
            textSelectionPlaying = playing
            let value = playing ? "auto" : "none"
            webView.evaluateJavaScript(
                "document.documentElement.style.setProperty('-webkit-user-select','\(value)');document.documentElement.style.setProperty('user-select','\(value)');",
                completionHandler: nil)
        }

        func place(in view: LiveScreenContainer) { apply(to: view) }

        /// Photographs the page once as a zoom starts, so the still can scale without asking WebKit to lay out again.
        func captureStill() {
            guard let webView = container?.webView, webView.bounds.width > 1, webView.bounds.height > 1 else { return }
            let configuration = WKSnapshotConfiguration()
            configuration.rect = webView.bounds
            Task { @MainActor [weak self, weak webView] in
                guard let webView else { return }
                let image = try? await webView.takeSnapshot(configuration: configuration)
                guard let self, let image, self.presentation.mode == .snapshot, let container = self.container else { return }
                container.still.image = image
                container.still.frame = self.visualBox
                container.still.isHidden = false
                container.webView.alphaValue = 0
            }
        }

        /// Brings the live page back once the zoom has been still for the settle delay.
        func armSettle() {
            settleToken &+= 1
            let token = settleToken
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(LiveZoomPresentation.settleDelay))
                guard let self, self.settleToken == token else { return }
                self.presentation.settle(at: Date().timeIntervalSinceReferenceDate)
                guard self.presentation.mode == .live, let container = self.container else { return }
                self.apply(to: container)
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, session?.loadID == loadID, let parsed = LiveFrameMessage(body: message.body) else { return }
            session?.receive(parsed)
        }

        /// A load must not turn the camera zoom back into a CSS zoom. Layout stays at CSS size.
        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            if webView.pageZoom != 1 { webView.pageZoom = 1 }
            if let container { place(in: container) }
        }

        /// The page has loaded. Two animation frames later it has been painted, and the picture can step aside.
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard self.navigation === navigation else { return }
            if webView.pageZoom != 1 { webView.pageZoom = 1 }
            textSelectionPlaying = nil
            if let container { place(in: container) }
            let load = loadID
            Task { [weak self, weak webView] in
                _ = try? await webView?.callAsyncJavaScript(Self.paintScript, contentWorld: .page)
                guard let self, self.loadID == load, self.session?.loadID == load else { return }
                self.session?.markPainted()
            }
        }

        /// Two frames, or 0.7 seconds, whichever comes first (a hidden page may not run frames).
        private static let paintScript = """
        await Promise.race([
          new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(() => done(true)))),
          new Promise((done) => setTimeout(() => done(false), 700)),
        ]);
        return true;
        """

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.targetFrame?.isMainFrame ?? true else { return .allow }
            guard let url = action.request.url else { return .allow }
            if url.scheme == "about" || url.scheme == "data" { return .allow }
            return .cancel
        }

        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for action: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? { nil }
    }
}

/// The page's web view. A pinch, or ⌘/⌃ with the wheel, goes to the canvas. A plain scroll does too,
/// unless the page is being used, in which case the page scrolls.
final class LivePageWebView: WKWebView {
    /// Point is in the board (the container), not the scale box. Return true when the canvas took the event.
    var onWheel: ((NSEvent, CGPoint) -> Bool)?
    /// True while the screen is being used. A double-click before that plays instead of selecting text.
    var playing = false
    var onDoubleClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        if !CanvasCardClick.pageReceives(playing: playing, mouseDownClickCount: event.clickCount) {
            onDoubleClick?()
            return
        }
        super.mouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        if onWheel?(event, boardPoint(event)) == true { return }
        super.scrollWheel(with: event)
    }

    override func magnify(with event: NSEvent) {
        if onWheel?(event, boardPoint(event)) == true { return }
        super.magnify(with: event)
    }

    /// In the container, which fills the board. The direct superview is the scale box, whose
    /// bounds are the page's CSS size, so a point there is not a board point.
    private func boardPoint(_ event: NSEvent) -> CGPoint {
        var view = superview
        while let current = view, !(current is LiveScreenContainer) { view = current.superview }
        return (view ?? superview)?.convert(event.locationInWindow, from: nil) ?? convert(event.locationInWindow, from: nil)
    }
}

/// Full-canvas view that holds the page. Clicks outside the frame fall through to the board.
final class LiveScreenContainer: NSView {
    let webView: LivePageWebView
    /// Frame is the on-screen box. Bounds are the CSS size. That ratio is the page's only scale.
    let scaleBox = LivePageScaleBox()
    /// The page photographed at the start of a zoom, scaled to the frame until the zoom settles.
    let still = ZoomStillView()
    let outline = ClickThroughView()
    var hotRects: [CGRect] = []
    var passThrough: [CGRect] = []
    var interactive = true
    /// True while the screen is being used. A double-click before that falls through to the canvas.
    var playing = false
    var stopped: NSHostingView<LiveStoppedOverlay>?
    var error: NSHostingView<LiveErrorPill>?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    init(webView: LivePageWebView) {
        self.webView = webView
        super.init(frame: .zero)
        outline.wantsLayer = true
        outline.layer?.borderWidth = 2
        outline.layer?.shadowOpacity = 0
        scaleBox.wantsLayer = true
        still.isHidden = true
        scaleBox.addSubview(webView)
        addSubview(scaleBox)
        addSubview(still)
        addSubview(outline)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard !passThrough.contains(where: { $0.contains(local) }) else { return nil }
        guard hotRects.contains(where: { $0.contains(local) }) else { return nil }
        // A hop keeps the page where it is but doesn't let the click through to the board.
        guard interactive else { return self }
        let clickCount = Self.mouseDownClickCount
        if !CanvasCardClick.pageReceives(playing: playing, mouseDownClickCount: clickCount) {
            return nil
        }
        return super.hitTest(point)
    }

    /// The click count of the mouse-down being hit-tested, or nil when this isn't a mouse-down.
    private static var mouseDownClickCount: Int? {
        guard let event = NSApp.currentEvent, event.type == .leftMouseDown else { return nil }
        return event.clickCount
    }

    func install(session: LiveScreenSession, state: LiveScreenSession.State, notice: String) {
        stopped = show(stopped, when: state == .stuck, in: self, content: LiveStoppedOverlay { Task { await session.reload() } })
        let failed = if case .failed(let text) = state { text } else { "" }
        let message = notice.isEmpty ? failed : notice
        error = show(error, when: !message.isEmpty, in: self, content: LiveErrorPill(message: message))
    }

    private func show<Content: View>(_ existing: NSHostingView<Content>?, when visible: Bool, in parent: NSView, content: Content) -> NSHostingView<Content>? {
        guard visible else {
            existing?.isHidden = true
            return existing
        }
        let host = existing ?? NSHostingView(rootView: content)
        host.sizingOptions = .intrinsicContentSize
        host.rootView = content
        host.isHidden = false
        if host.superview == nil { parent.addSubview(host) }
        return host
    }
}

/// A still of the live page. It does not take clicks, so a pinch keeps zooming the canvas.
final class ZoomStillView: NSView {
    var image: NSImage? {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, dirtyRect.intersects(bounds) else { return }
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

/// Holds the web view at its CSS size and draws it at the on-screen box. Flipped, like the board.
final class LivePageScaleBox: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
}

final class ClickThroughView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Over the sleeping picture while the screen wakes, so a slow open reads as working, not as broken.
struct LiveOpeningHint: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: OrionSpacing.xs) {
            ProgressView().controlSize(.small)
            Text("Opening…")
        }
        .font(OrionFont.ui(size: 13))
        .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
        .padding(.horizontal, OrionSpacing.md)
        .padding(.vertical, OrionSpacing.xs)
        .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .capsule)
    }
}

struct LiveErrorPill: View {
    let message: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text("This screen hit an error: \(String(message.prefix(120)))")
            .font(OrionFont.ui(size: 13))
            .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, OrionSpacing.md)
            .padding(.vertical, OrionSpacing.xs)
            .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .capsule)
    }
}

struct LiveStoppedOverlay: View {
    let reload: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: OrionSpacing.sm) {
            Text("This screen stopped responding")
            Button("Reload", action: reload)
                .buttonStyle(.borderless)
        }
        .font(OrionFont.ui(size: 13))
        .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
        .multilineTextAlignment(.center)
        .padding(OrionSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(OrionColorRole.canvas.resolve(in: scheme))
    }
}
