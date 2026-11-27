import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Waly on the workspace: the live transcript beside your wand cursor while it
/// listens; afterwards the figure stands where you sent from, with its bubble or pill.
struct WalyLayer: View {
    let controller: WalyController
    let bounds: CGSize

    var body: some View {
        ZStack(alignment: .topLeading) {
            if controller.state.isListening {
                let live = controller.listener.isPreparing ? "Getting Waly's ears ready…" : controller.listener.transcript
                VStack(alignment: .leading, spacing: OrionSpacing.xs) {
                    if let reply = controller.reply, reply.style == .bubble { WalyBubble(text: reply.text) }
                    if !live.isEmpty { WalyPill(text: live, isLive: true) }
                }
                .offset(x: clampX(controller.pointer.x + 30, width: 280), y: clampLiveY(controller.pointer.y + 26))
            } else if controller.state.isVisible || controller.reply != nil {
                HStack(alignment: .top, spacing: OrionSpacing.xs) {
                    WalyFigure(state: controller.state, level: controller.listener.level)
                    if let reply = controller.reply {
                        if reply.style == .bubble { WalyBubble(text: reply.text) } else { WalyPill(text: reply.text) }
                    }
                }
                .offset(x: clampX(controller.anchor.x, width: 300), y: clampY(controller.anchor.y))
                .transition(.opacity)
            }
        }
        // Fills whatever it is laid over; `bounds` is only for clamping, so it never sizes the workspace.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.snappy(duration: OrionMotion.standard), value: controller.state)
        .allowsHitTesting(false)
    }

    private func clampX(_ x: CGFloat, width: CGFloat) -> CGFloat { min(max(OrionSpacing.sm, x), max(OrionSpacing.sm, bounds.width - width)) }
    /// Keeps the live words on screen and clear of the tool palette.
    private func clampLiveY(_ y: CGFloat) -> CGFloat {
        min(max(OrionSpacing.sm, y), max(OrionSpacing.sm, bounds.height - WorkspaceToolPalette.overlayHeight - 120))
    }
    private func clampY(_ y: CGFloat) -> CGFloat { min(max(OrionSpacing.sm, y - OrionSpacing.xxl), max(OrionSpacing.sm, bounds.height - 140)) }
}

/// Watches ⌥ taps and the mouse inside the workspace window without consuming events.
struct WalyInputObserver: NSViewRepresentable {
    let tap: () -> Void
    let pointer: (CGPoint) -> Void
    /// esc was pressed; returns true when Waly used it (the event then goes no further).
    let escape: () -> Bool

    func makeNSView(context: Context) -> ObserverView { ObserverView() }
    func updateNSView(_ view: ObserverView, context: Context) {
        view.tap = tap
        view.pointer = pointer
        view.escape = escape
    }
    static func dismantleNSView(_ view: ObserverView, coordinator: ()) { view.stop() }

    final class ObserverView: NSView {
        var tap: (() -> Void)?
        var pointer: ((CGPoint) -> Void)?
        var escape: (() -> Bool)?
        private var monitor: Any?
        private weak var observedWindow: NSWindow?
        private var previousAcceptsMouseMoved = false
        private var detector = OptionTapDetector()

        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            observedWindow = window
            previousAcceptsMouseMoved = window.acceptsMouseMovedEvents
            window.acceptsMouseMovedEvents = true
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .mouseMoved, .leftMouseDragged]
            ) { [weak self] event in
                guard let self else { return event }
                return self.observe(event) ? nil : event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            observedWindow?.acceptsMouseMovedEvents = previousAcceptsMouseMoved
            observedWindow = nil
            detector = OptionTapDetector()
        }

        /// Returns true when the event was used up and must not reach the view under it.
        private func observe(_ event: NSEvent) -> Bool {
            guard event.window === window, window?.isKeyWindow == true, !isHiddenOrHasHiddenAncestor else {
                detector.interrupt()
                return false
            }
            switch event.type {
            case .flagsChanged:
                let flags = event.modifierFlags
                let others = !flags.intersection([.control, .shift, .command, .function]).isEmpty
                if detector.flagsChanged(keyCode: event.keyCode, option: flags.contains(.option),
                                         otherModifiers: others, at: event.timestamp) {
                    tap?()
                }
            case .mouseMoved, .leftMouseDragged:
                pointer?(convert(event.locationInWindow, from: nil))
                // The monitor runs before the event is dispatched; views under the
                // mouse reset the cursor afterwards, so put the wand back after them.
                if WalyCursor.isPushed { DispatchQueue.main.async { WalyCursor.reassert() } }
            default:
                detector.interrupt()
                if event.type == .leftMouseDown || event.type == .rightMouseDown {
                    pointer?(convert(event.locationInWindow, from: nil))
                }
                if event.type == .keyDown, event.keyCode == 53, escape?() == true { return true }
            }
            return false
        }
    }
}
