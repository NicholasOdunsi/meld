import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Waly follows the pointer during voice input, then the active edit target.
struct WalyLayer: View {
    let controller: WalyController
    let bounds: CGSize
    var showsActions = false
    @State private var replySize: CGSize = .zero
    @State private var resultFrame: CGRect = .zero

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            if controller.state.isListening {
                WalyCursor(expression: controller.expression, pointer: controller.pointer, bounds: bounds)
                let transcript = controller.listener.transcript
                let live = controller.listener.isPreparing || controller.state == .summoned
                    ? "Getting Waly's ears ready…"
                    : (transcript.isEmpty ? "Listening…" : transcript)
                VStack(alignment: .leading, spacing: OrionSpacing.xs) {
                    if controller.resultIsShowing, let text = controller.reply?.text {
                        WalyResultPill(text: text)
                    } else if let reply = controller.reply, reply.style == .bubble {
                        WalyBubble(text: reply.text)
                    }
                    WalyPill(text: live, isLive: true)
                }
                .offset(x: clampX(controller.pointer.x + 30, width: 280), y: clampLiveY(controller.pointer.y + 26))
            } else if controller.resultIsShowing || (!showsActions && (controller.state.isVisible || controller.reply != nil)) {
                let origin = WalyFigure.origin(at: controller.anchor, in: bounds)
                if !showsActions {
                    WalyFigure(expression: controller.expression)
                        .offset(x: origin.x, y: origin.y)
                }
                Group {
                    if let reply = controller.reply {
                        if controller.resultIsShowing {
                            WalyResultPill(text: reply.text)
                        } else if reply.style == .bubble {
                            WalyBubble(text: reply.text)
                        } else {
                            WalyPill(text: reply.text)
                        }
                    }
                }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { replySize = $0 }
                .offset(x: WalyFigure.bubbleX(from: origin, width: replySize.width, in: bounds),
                        y: min(origin.y, max(0, bounds.height - replySize.height)))
                .transition(.opacity)
            }
            let background = controller.jobs.beside(controller.session)
            if !background.isEmpty {
                WalyJobList(jobs: background)
                    .offset(x: clampX(controller.anchor.x, width: 220),
                            y: min(bounds.height - 120, controller.anchor.y + WalyFigure.side))
            }
            if controller.resultIsShowing, resultFrame.width > 1 {
                WalyResultSensor(hot: resultFrame,
                                 onHover: { controller.setResultHover($0) },
                                 onClick: { controller.openResult() })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .coordinateSpace(name: WalyResultPill.space)
        .onPreferenceChange(WalyResultFrameKey.self) { resultFrame = $0 }
        // Fills whatever it is laid over; `bounds` is only for clamping, so it never sizes the workspace.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(reduceMotion ? nil : .snappy(duration: OrionMotion.standard), value: controller.state)
        .allowsHitTesting(false)
    }

    private func clampX(_ x: CGFloat, width: CGFloat) -> CGFloat { min(max(OrionSpacing.sm, x), max(OrionSpacing.sm, bounds.width - width)) }
    /// Keeps the live words on screen and clear of the tool palette.
    private func clampLiveY(_ y: CGFloat) -> CGFloat {
        min(max(OrionSpacing.sm, y), max(OrionSpacing.sm, bounds.height - WorkspaceToolPalette.overlayHeight - 120))
    }
}

/// Watches ⌥ taps and routes circle drags ahead of the native pane views.
struct WalyInputObserver: NSViewRepresentable {
    let controller: WalyController
    let tap: () -> Void
    /// esc was pressed; returns true when Waly used it (the event then goes no further).
    let escape: () -> Bool

    func makeNSView(context: Context) -> ObserverView { ObserverView() }
    func updateNSView(_ view: ObserverView, context: Context) {
        view.controller = controller
        view.tap = tap
        view.escape = escape
    }
    static func dismantleNSView(_ view: ObserverView, coordinator: ()) { view.stop() }

    final class ObserverView: NSView {
        weak var controller: WalyController?
        var tap: (() -> Void)?
        var escape: (() -> Bool)?
        private var monitor: Any?
        private weak var observedWindow: NSWindow?
        private var previousAcceptsMouseMoved = false
        private var detector = OptionTapDetector()
        private var stroke: (start: CGPoint, session: Int)?

        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            observedWindow = window
            previousAcceptsMouseMoved = window.acceptsMouseMovedEvents
            window.acceptsMouseMovedEvents = true
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.flagsChanged, .keyDown, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .mouseMoved]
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
            stroke = nil
        }

        /// Returns true when the event was used up and must not reach the view under it.
        private func observe(_ event: NSEvent) -> Bool {
            guard event.window === window, window?.isKeyWindow == true, !isHiddenOrHasHiddenAncestor else {
                if event.type == .leftMouseDown, controller?.state.isListening == true {
                    WalyDebugLog.write("mouseDown skipped while \(controller?.state.rawValue ?? "?"): sameWindow=\(event.window === window) key=\(window?.isKeyWindow == true) hidden=\(isHiddenOrHasHiddenAncestor)")
                }
                detector.interrupt()
                return false
            }
            let point = convert(event.locationInWindow, from: nil)
            switch event.type {
            case .flagsChanged:
                let flags = event.modifierFlags
                let others = !flags.intersection([.control, .shift, .command, .function]).isEmpty
                if detector.flagsChanged(keyCode: event.keyCode, option: flags.contains(.option),
                                         otherModifiers: others, at: event.timestamp) {
                    tap?()
                }
            case .mouseMoved, .leftMouseDragged:
                controller?.pointer = point
                if trackStroke(event.type, at: point) { return true }
                // The monitor runs before the event is dispatched; views under the
                // mouse reset the cursor afterwards, so put the arrow back after them.
                if WalyCursor.isPushed { DispatchQueue.main.async { WalyCursor.reassert() } }
            default:
                detector.interrupt()
                if event.type == .leftMouseDown || event.type == .rightMouseDown {
                    controller?.pointer = point
                }
                if trackStroke(event.type, at: point) { return true }
                if event.type == .keyDown, event.keyCode == 53, escape?() == true { return true }
            }
            return false
        }

        /// A consumed press owns the whole drag, even if Waly stops listening before release.
        func trackStroke(_ type: NSEvent.EventType, at point: CGPoint) -> Bool {
            if type == .leftMouseDown {
                stroke = nil
                let state = controller?.state.rawValue ?? "none"
                guard let controller, controller.state == .listening || controller.state == .summoned,
                      bounds.contains(point) else {
                    WalyDebugLog.write("mouseDown ignored state=\(state) inBounds=\(bounds.contains(point)) at=\(Int(point.x)),\(Int(point.y)) size=\(Int(bounds.width))x\(Int(bounds.height))")
                    return false
                }
                WalyDebugLog.write("mouseDown taken state=\(state) at=\(Int(point.x)),\(Int(point.y))")
                stroke = (point, controller.session)
                return true
            }
            guard type == .leftMouseDragged || type == .leftMouseUp, let stroke else { return false }
            if type == .leftMouseUp { self.stroke = nil }
            guard let controller, controller.isCurrent(stroke.session) else { return true }
            if type == .leftMouseDragged, controller.state == .listening || controller.state == .summoned,
               hypot(point.x - stroke.start.x, point.y - stroke.start.y) >= 4 {
                controller.beginStroke(at: stroke.start)
            }
            controller.extendStroke(to: point)
            if type == .leftMouseUp {
                controller.endStroke()
                WalyDebugLog.write("mouseUp strokes=\(controller.strokes.count) points=\(controller.strokes.last?.count ?? 0) state=\(controller.state.rawValue)")
            }
            return true
        }
    }
}
