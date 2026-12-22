import SwiftUI

/// Keep the panel on the workspace's display even when the workspace is windowed.
/// Only chat takes key focus, so drawing and the second Option tap still reach the workspace.
struct WalyPanelAnchor: NSViewRepresentable {
    let controller: WalyController

    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.panel.controller = controller
        return anchor
    }

    func updateNSView(_ view: Anchor, context: Context) {
        view.panel.updateFocus(editing: controller.chatOpen)
    }

    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.detach() }

    final class Anchor: NSView {
        let panel = Panel()
        private var available: CGFloat = 0
        private var size = CGSize(width: 210, height: WalyCapsuleLayout.header)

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
        }

        @objc private func hidePanel() { panel.orderOut(nil) }

        @objc private func place() {
            guard let window, !window.isMiniaturized, let screen = window.screen,
                  let controller = panel.controller else { return }
            let width = screen.visibleFrame.width - 24
            if available != width {
                available = width
                let host = NSHostingView(rootView: WalyCapsule(controller: controller, available: width)
                    .fixedSize()
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] value in
                        guard let self else { return }
                        self.size = value
                        self.resize()
                    })
                host.appearance = NSAppearance(named: .darkAqua)
                host.sizingOptions = []
                panel.contentView = host
            }
            resize()
            panel.orderFront(nil)
            panel.updateFocus(editing: controller.chatOpen)
        }

        private func resize() {
            guard let screen = window?.screen else { return }
            let top = min(screen.visibleFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top) - 12
            let frame = NSRect(x: screen.frame.midX - size.width / 2, y: top - size.height,
                               width: size.width, height: size.height).integral
            if frame != panel.frame { panel.setFrame(frame, display: true) }
        }
    }

    final class Panel: NSPanel {
        weak var controller: WalyController?
        override var canBecomeKey: Bool { controller?.chatOpen == true }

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

        func updateFocus(editing: Bool) {
            if editing && isVisible && !isKeyWindow { makeKey() }
            if !editing && isKeyWindow { resignKey(); NSApp.mainWindow?.makeKey() }
        }

        override func sendEvent(_ event: NSEvent) {
            if event.type == .keyDown,
               let command = WalyCapsuleKeys.command(keyCode: event.keyCode, modifiers: event.modifierFlags,
                                                     editing: firstResponder is NSTextView,
                                                     marked: (firstResponder as? NSTextView)?.hasMarkedText() == true) {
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
    }
}
