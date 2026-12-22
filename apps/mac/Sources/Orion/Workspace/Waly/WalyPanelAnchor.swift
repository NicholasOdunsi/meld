import SwiftUI

/// Keep the panel on the workspace's display even when the workspace is windowed.
/// Only chat takes key focus, so drawing and the second Option tap still reach the workspace.
struct WalyPanelAnchor: NSViewRepresentable {
    let controller: WalyController

    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.panel.controller = controller
        anchor.watch()
        return anchor
    }

    func updateNSView(_ view: Anchor, context: Context) {
        view.panel.controller = controller
        view.refresh()
        view.panel.syncFocus(chatOpen: controller.chatOpen, listOpen: controller.listOpen,
                             request: controller.focusRequest)
    }

    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.detach() }

    final class Anchor: NSView {
        let panel = Panel()
        private var available: CGFloat = 0
        private var size = CGSize(width: 210, height: WalyCapsuleLayout.header)
        private var shrink: Task<Void, Never>?
        private var watching = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard let window else { return }
            let center = NotificationCenter.default
            for name in [NSWindow.didChangeScreenNotification, NSWindow.didDeminiaturizeNotification,
                         NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
                         NSWindow.didBecomeMainNotification] {
                center.addObserver(self, selector: #selector(place), name: name, object: window)
            }
            center.addObserver(self, selector: #selector(place),
                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
            for name in [NSWindow.didMiniaturizeNotification, NSWindow.willCloseNotification] {
                center.addObserver(self, selector: #selector(hidePanel), name: name, object: window)
            }
            place()
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
            hidePanel()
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
            } onChange: { [weak self] in
                Task { @MainActor in
                    self?.watching = false
                    self?.refresh()
                    self?.watch()
                    if let controller = self?.panel.controller {
                        self?.panel.syncFocus(chatOpen: controller.chatOpen, listOpen: controller.listOpen,
                                              request: controller.focusRequest)
                    }
                }
            }
        }

        func refresh() {
            guard available > 0, let controller = panel.controller,
                  let host = panel.contentView as? NSHostingView<AnyView> else { return }
            host.rootView = capsule(controller)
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

        @objc private func place() {
            guard let window, !window.isMiniaturized, let screen = window.screen,
                  let controller = panel.controller else { return }
            let width = screen.visibleFrame.width - 24
            if available != width {
                available = width
                let host = NSHostingView(rootView: capsule(controller))
                host.appearance = NSAppearance(named: .darkAqua)
                host.sizingOptions = []
                panel.contentView = host
            } else {
                refresh()
            }
            resize(animated: false)
            panel.orderFront(nil)
            watch()
            panel.syncFocus(chatOpen: controller.chatOpen, listOpen: controller.listOpen,
                             request: controller.focusRequest)
        }

        /// Grow with the content. On close, keep the window until the capsule has finished shrinking,
        /// so the collapse does not flash a square and the open does not drop then rise.
        private func contentChanged(to value: CGSize) {
            let shrinking = value.width < size.width - 0.5 || value.height < size.height - 0.5
            let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if shrinking, !reduce {
                shrink?.cancel()
                shrink = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(480))
                    guard let self, !Task.isCancelled else { return }
                    self.size = value
                    self.resize(animated: false)
                }
                return
            }
            shrink?.cancel()
            size = value
            resize(animated: !reduce && (value.height > panel.frame.height + 1 || value.width > panel.frame.width + 1))
        }

        private func resize(animated: Bool) {
            guard let screen = window?.screen else { return }
            let top = min(screen.visibleFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top) - 12
            let frame = NSRect(x: screen.frame.midX - size.width / 2, y: top - size.height,
                               width: size.width, height: size.height).integral
            guard frame != panel.frame else { return }
            if animated {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.46
                    context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
                    panel.animator().setFrame(frame, display: true)
                }
                // AppKit animations can stall until the next display pass. Land on the
                // final frame so the capsule never stays at the old size.
                Task { [weak panel] in
                    try? await Task.sleep(for: .milliseconds(480))
                    guard let panel, panel.frame.size != frame.size else { return }
                    panel.setFrame(frame, display: true)
                }
            } else {
                panel.setFrame(frame, display: true)
            }
        }
    }

    final class Panel: NSPanel {
        weak var controller: WalyController?
        private var servedFocus = 0
        var servedFocusForTests: Int { servedFocus }
        /// The capsule can take keys when the user opens or clicks the chat or the task list.
        override var canBecomeKey: Bool { controller?.chatOpen == true || controller?.listOpen == true }

        init() {
            super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            isReleasedWhenClosed = false
            backgroundColor = .clear
            isOpaque = false
            hasShadow = true
            level = .floating
            collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            hidesOnDeactivate = false
            isMovable = false
            // The capsule stays black in both appearances, so AppKit text stays white.
            appearance = NSAppearance(named: .darkAqua)
        }

        func syncFocus(chatOpen: Bool, listOpen: Bool, request: Int) {
            if (chatOpen || listOpen), request != servedFocus, isVisible {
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
            if controller?.chatOpen == true {
                controller?.requestChatFocus()
                makeKey()
            } else if controller?.listOpen == true {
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
