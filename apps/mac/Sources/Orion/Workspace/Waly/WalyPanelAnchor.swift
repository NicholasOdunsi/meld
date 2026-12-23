import SwiftUI

/// Keep the capsule inside Orion's window. It is a child of that window, at normal level,
/// and it hides when Orion is inactive. Only a user action takes the keyboard.
struct WalyPanelAnchor: NSViewRepresentable {
    let controller: WalyController
    /// Tests inject this. Production uses whether Orion is the active app.
    var isActive: @MainActor () -> Bool = { WalyPanelAnchor.orionIsActive() }
    /// Tests inject this so a runner with Reduce Motion still exercises the glide.
    /// Production leaves it nil and the capsule follows the system setting.
    var reduceMotion: Bool? = nil

    /// True in the running app when Orion is frontmost.
    @MainActor
    static func orionIsActive() -> Bool { NSApp.isActive }

    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.panel.controller = controller
        anchor.isActive = isActive
        anchor.panel.isActive = isActive
        anchor.reduceMotion = reduceMotion
        anchor.watch()
        return anchor
    }

    func updateNSView(_ view: Anchor, context: Context) {
        view.panel.controller = controller
        view.isActive = isActive
        view.panel.isActive = isActive
        view.reduceMotion = reduceMotion
        view.refresh()
        view.panel.syncFocus(chatOpen: controller.chatOpen, listOpen: controller.listOpen,
                             request: controller.focusRequest, active: isActive())
    }

    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.detach() }

    final class Anchor: NSView {
        let panel = Panel()
        var isActive: @MainActor () -> Bool = { WalyPanelAnchor.orionIsActive() }
        var reduceMotion: Bool?
        /// The most the capsule may take: the content area less its margins.
        private var room = CGSize.zero
        /// What the capsule last asked the window to be.
        private var size = CGSize(width: 210, height: WalyCapsuleLayout.header)
        private var watching = false
        private var showing = false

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
            // macOS posts Space changes only on the workspace's own notification center.
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(place), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
            center.addObserver(self, selector: #selector(place),
                               name: NSApplication.didBecomeActiveNotification, object: nil)
            center.addObserver(self, selector: #selector(hide),
                               name: NSApplication.didResignActiveNotification, object: nil)
            for name in [NSWindow.didMiniaturizeNotification, NSWindow.willCloseNotification] {
                center.addObserver(self, selector: #selector(hide), name: name, object: window)
            }
            panel.keyChanged = { [weak self] in self?.refresh() }
            place()
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            hide()
            if panel.parent != nil { panel.parent?.removeChildWindow(panel) }
            panel.contentView = nil
            room = .zero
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
            guard room != .zero, let controller = panel.controller,
                  let host = panel.contentView as? CapsuleHost else { return }
            host.show(capsule(controller))
        }

        private func capsule(_ controller: WalyController) -> AnyView {
            let capsule = WalyCapsule(controller: controller, room: room,
                                      resize: { [weak self] value in
                                          self?.size = value
                                          self?.resize()
                                      },
                                      moved: { [weak self] in
                                          DispatchQueue.main.async { self?.panel.invalidateShadow() }
                                      },
                                      keyboard: panel.isKeyWindow)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if let reduceMotion {
                return AnyView(capsule.environment(\._accessibilityReduceMotion, reduceMotion))
            }
            return AnyView(capsule)
        }

        /// Every way the capsule goes away comes through here. The draft, chat and jobs survive,
        /// but the microphone must not stay on behind a capsule nobody can see.
        @objc private func hide() {
            panel.orderOut(nil)
            guard showing else { return }
            showing = false
            panel.controller?.applicationResignedActive()
        }

        @objc func place() {
            guard let window, !window.isMiniaturized, window.isOnActiveSpace, isActive(),
                  let controller = panel.controller else {
                hide()
                return
            }
            let content = window.contentView?.bounds ?? window.frame
            room = CGSize(width: max(0, content.width - 24), height: max(0, content.height - 24))
            // The same host is kept across sizes, so the cursor and scroll position stay put.
            if let host = panel.contentView as? CapsuleHost {
                host.show(capsule(controller))
            } else {
                let host = CapsuleHost()
                host.appearance = NSAppearance(named: .darkAqua)
                host.show(capsule(controller))
                panel.contentView = host
            }
            if panel.parent !== window {
                panel.parent?.removeChildWindow(panel)
                window.addChildWindow(panel, ordered: .above)
            }
            resize()
            panel.orderFront(nil)
            if !showing {
                showing = true
                controller.applicationBecameActive()
                // Coming back is not the user opening the chat, so a request made while hidden
                // must not take the keyboard.
                panel.adoptFocusRequest(controller.focusRequest)
            }
            watch()
            panel.syncFocus(chatOpen: controller.chatOpen, listOpen: controller.listOpen,
                             request: controller.focusRequest, active: isActive())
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
            panel.invalidateShadow()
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
        /// The keyboard arrived or left, so the field's outline has to follow.
        var keyChanged: (@MainActor () -> Void)?
        override func becomeKey() {
            super.becomeKey()
            keyChanged?()
        }
        override func resignKey() {
            super.resignKey()
            keyChanged?()
        }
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

        /// Records the current request without taking the keyboard.
        func adoptFocusRequest(_ request: Int) {
            servedFocus = request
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
                    Task { await controller?.toggleChat() }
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
