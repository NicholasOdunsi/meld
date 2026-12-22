import SwiftUI

/// Keep the capsule inside Orion's window. It is a child of that window, at normal level,
/// and it hides when Orion is inactive. Only a user action takes the keyboard.
struct WalyPanelAnchor: NSViewRepresentable {
    let controller: WalyController
    /// Tests inject this. Production uses whether Orion is the active app.
    var isActive: @MainActor () -> Bool = { WalyPanelAnchor.orionIsActive() }

    /// True in the running app when Orion is frontmost. Tests usually have no active app,
    /// so they treat the process as active unless a test injects otherwise.
    @MainActor
    static func orionIsActive() -> Bool {
        if NSClassFromString("XCTestCase") != nil { return true }
        return NSApp.isActive
    }

    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.panel.controller = controller
        anchor.isActive = isActive
        anchor.panel.isActive = isActive
        anchor.watch()
        return anchor
    }

    func updateNSView(_ view: Anchor, context: Context) {
        view.panel.controller = controller
        view.isActive = isActive
        view.panel.isActive = isActive
        view.refresh()
        view.panel.syncFocus(chatOpen: controller.chatOpen, listOpen: controller.listOpen,
                             request: controller.focusRequest, active: isActive())
    }

    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.detach() }

    final class Anchor: NSView {
        let panel = Panel()
        var isActive: @MainActor () -> Bool = { WalyPanelAnchor.orionIsActive() }
        private var available: CGFloat = 0
        private var size = CGSize(width: 210, height: WalyCapsuleLayout.header)
        private var watching = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard let window else { return }
            let center = NotificationCenter.default
            for name in [NSWindow.didChangeScreenNotification, NSWindow.didDeminiaturizeNotification,
                         NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
                         NSWindow.didBecomeMainNotification, NSWindow.didMoveNotification,
                         NSWindow.didResizeNotification] {
                center.addObserver(self, selector: #selector(place), name: name, object: window)
            }
            center.addObserver(self, selector: #selector(place),
                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
            center.addObserver(self, selector: #selector(place),
                               name: NSWorkspace.activeSpaceDidChangeNotification, object: NSWorkspace.shared)
            center.addObserver(self, selector: #selector(place),
                               name: NSApplication.didBecomeActiveNotification, object: nil)
            center.addObserver(self, selector: #selector(hideForInactive),
                               name: NSApplication.didResignActiveNotification, object: nil)
            for name in [NSWindow.didMiniaturizeNotification, NSWindow.willCloseNotification] {
                center.addObserver(self, selector: #selector(hidePanel), name: name, object: window)
            }
            place()
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
            hidePanel()
            if panel.parent != nil { panel.parent?.removeChildWindow(panel) }
            panel.contentView = nil
            available = 0
            watching = false
        }

        /// The capsule lives on its own panel, so it has to follow Waly even when the
        /// workspace view is not the one SwiftUI is updating.
        func watch() {
            guard !watching, let controller = panel.controller else { return }
            watching = true
            withObservationTracking {
                _ = controller.state
                _ = controller.chatOpen
                _ = controller.listOpen
                _ = controller.reply
                _ = controller.draft
                _ = controller.prompt?.message
                _ = controller.jobs.running.count
                _ = controller.listener.transcript
                _ = controller.focusRequest
                _ = controller.finishing
            } onChange: { [weak self] in
                Task { @MainActor in
                    self?.watching = false
                    self?.refresh()
                    self?.watch()
                    if let controller = self?.panel.controller {
                        self?.panel.syncFocus(chatOpen: controller.chatOpen, listOpen: controller.listOpen,
                                              request: controller.focusRequest, active: self?.isActive() == true)
                    }
                }
            }
        }

        func refresh() {
            guard available > 0, let controller = panel.controller,
                  let host = panel.contentView as? CapsuleHost else { return }
            host.show(capsule(controller))
        }

        private func capsule(_ controller: WalyController) -> AnyView {
            AnyView(
                WalyCapsule(controller: controller, available: available)
                    .fixedSize()
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] value in
                        self?.contentChanged(to: value)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            )
        }

        @objc private func hidePanel() { panel.orderOut(nil) }

        /// Hide without tearing the capsule down, so the draft, chat and jobs survive.
        @objc private func hideForInactive() { panel.orderOut(nil) }

        @objc func place() {
            guard let window, !window.isMiniaturized, window.isOnActiveSpace, isActive(),
                  let controller = panel.controller else {
                panel.orderOut(nil)
                return
            }
            let content = window.contentView?.bounds ?? window.frame
            let width = max(0, content.width - 24)
            if available != width {
                available = width
                let host = CapsuleHost()
                host.appearance = NSAppearance(named: .darkAqua)
                host.show(capsule(controller))
                panel.contentView = host
            } else {
                refresh()
            }
            if panel.parent !== window {
                panel.parent?.removeChildWindow(panel)
                window.addChildWindow(panel, ordered: .above)
            }
            resize()
            panel.orderFront(nil)
            watch()
            panel.syncFocus(chatOpen: controller.chatOpen, listOpen: controller.listOpen,
                             request: controller.focusRequest, active: isActive())
        }

        /// Grow and shrink at once. The content stays pinned to the top so the corners stay round.
        private func contentChanged(to value: CGSize) {
            size = value
            resize()
        }

        private func resize() {
            guard let window, let content = window.contentView else { return }
            let contentRect = window.convertToScreen(content.convert(content.bounds, to: nil))
            let capped = min(size.width, max(0, contentRect.width - 24))
            let top = contentRect.maxY - 12
            let frame = NSRect(x: contentRect.midX - capped / 2, y: top - size.height,
                               width: capped, height: size.height).integral
            guard frame != panel.frame else { return }
            panel.setFrame(frame, display: true)
            panel.contentView?.needsLayout = true
            panel.contentView?.layoutSubtreeIfNeeded()
        }
    }

    /// Pins the capsule to the top of the panel so a shrinking window never shows square corners.
    final class CapsuleHost: NSView {
        private var hosting: NSHostingView<AnyView>?
        override var isOpaque: Bool { false }

        func show(_ root: AnyView) {
            if let hosting {
                hosting.rootView = root
            } else {
                let view = NSHostingView(rootView: root)
                view.sizingOptions = [.intrinsicContentSize]
                view.wantsLayer = true
                view.layer?.isOpaque = false
                view.layer?.backgroundColor = NSColor.clear.cgColor
                addSubview(view)
                hosting = view
            }
            wantsLayer = true
            layer?.isOpaque = false
            layer?.backgroundColor = NSColor.clear.cgColor
            needsLayout = true
            layoutSubtreeIfNeeded()
        }

        override func layout() {
            super.layout()
            guard let hosting else { return }
            hosting.frame = bounds
        }
    }

    final class Panel: NSPanel {
        weak var controller: WalyController?
        var isActive: @MainActor () -> Bool = { WalyPanelAnchor.orionIsActive() }
        private var servedFocus: Int?
        var servedFocusForTests: Int { servedFocus ?? 0 }
        /// The capsule can take keys when the user opens or clicks the chat or the task list.
        override var canBecomeKey: Bool { controller?.chatOpen == true || controller?.listOpen == true }

        init() {
            super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            isReleasedWhenClosed = false
            backgroundColor = .clear
            isOpaque = false
            hasShadow = true
            level = .normal
            collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
            hidesOnDeactivate = false
            isMovable = false
            // The capsule stays black in both appearances, so AppKit text stays white.
            appearance = NSAppearance(named: .darkAqua)
        }

        func syncFocus(chatOpen: Bool, listOpen: Bool, request: Int, active: Bool) {
            // A rebuilt panel starts at the current request, so opening a dialog does not steal the keyboard.
            if servedFocus == nil {
                servedFocus = request
                return
            }
            // Hidden or inactive: remember the request, but do not take the keyboard on return.
            guard active, isVisible else {
                servedFocus = request
                if isKeyWindow {
                    resignKey()
                    NSApp.mainWindow?.makeKey()
                }
                return
            }
            if (chatOpen || listOpen), request != servedFocus {
                servedFocus = request
                makeKey()
            }
            if !chatOpen, !listOpen, isKeyWindow {
                resignKey()
                NSApp.mainWindow?.makeKey()
            }
        }

        override func mouseDown(with event: NSEvent) {
            // A click is the user asking for the chat or the list. Becoming main later is not.
            if isActive(), controller?.chatOpen == true {
                controller?.requestChatFocus()
                makeKey()
            } else if isActive(), controller?.listOpen == true {
                makeKey()
            }
            super.mouseDown(with: event)
        }

        override func sendEvent(_ event: NSEvent) {
            if event.type == .keyDown,
               let command = WalyCapsuleKeys.command(keyCode: event.keyCode, modifiers: event.modifierFlags,
                                                     editing: firstResponder is NSTextView,
                                                     marked: composing) {
                switch command {
                case .collapse:
                    if controller?.collapse() == true { return }
                case .send:
                    controller?.sendDraft()
                    return
                case .expand:
                    Task { await controller?.expandChat() }
                    return
                case .list:
                    if controller?.jobs.running.isEmpty == false {
                        controller?.listOpen.toggle()
                        if controller?.listOpen == true { controller?.requestListFocus() }
                    }
                    return
                }
            }
            super.sendEvent(event)
        }

        /// True while the composer is in the middle of a Japanese or Chinese conversion.
        private var composing: Bool {
            (firstResponder as? NSTextView)?.hasMarkedText() == true
        }
    }
}
