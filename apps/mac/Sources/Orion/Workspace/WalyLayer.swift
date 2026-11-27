import AppKit
import OrionDesignSystem
import SwiftUI

/// Mounted only for a summons beside an open pane. The wand swings once and falls away.
struct WalyLayer: View {
    let message: WalyMessage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lift: CGFloat = 8
    @State private var angle = -28.0
    @State private var opacity = 0.0

    var body: some View {
        HStack(alignment: .bottom, spacing: OrionSpacing.xs) {
            if let message {
                Text(message.text)
                    .font(OrionFont.ui(size: 12))
                    .foregroundStyle(OrionColor.black.color)
                    .padding(OrionSpacing.sm)
                    .frame(width: 220, alignment: .leading)
                    .background(OrionColor.offWhite.color, in: PixelCorners())
            }
            if let wand = WorkspaceArt.image(.wand) {
                Image(nsImage: wand)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .frame(width: OrionSpacing.lg, height: OrionSpacing.xxl)
                    .rotationEffect(.degrees(reduceMotion ? 0 : angle), anchor: .bottom)
                    .offset(y: reduceMotion ? 0 : lift)
                    .opacity(opacity)
                    .accessibilityLabel("Waly")
            }
        }
        .task { await playSwing() }
    }

    private func playSwing() async {
        if reduceMotion {
            opacity = 1
        } else {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.72)) {
                lift = -8
                opacity = 1
            }
        }
        do {
            try await Task.sleep(for: .milliseconds(170))
            if !reduceMotion {
                withAnimation(.easeOut(duration: 0.24)) {
                    angle = 38
                    lift = -16
                }
            }
            try await Task.sleep(for: .milliseconds(320))
            withAnimation(reduceMotion ? nil : .easeIn(duration: 0.23)) {
                angle = 56
                lift = 6
                opacity = 0
            }
        } catch {
            // A new summons or leaving the workspace removes this animation.
        }
    }

}

/// Observe a standalone Option tap within the workspace window without consuming events.
struct WalyOptionObserver: NSViewRepresentable {
    let summon: () -> Void

    func makeNSView(context: Context) -> ObserverView { ObserverView() }
    func updateNSView(_ view: ObserverView, context: Context) { view.summon = summon }
    static func dismantleNSView(_ view: ObserverView, coordinator: ()) { view.stop() }

    final class ObserverView: NSView {
        var summon: (() -> Void)?
        private var monitor: Any?
        private var pressed: (keyCode: UInt16, timestamp: TimeInterval)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
                self?.observe(event)
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            pressed = nil
        }

        private func observe(_ event: NSEvent) {
            guard event.window === window, window?.isKeyWindow == true, !isHiddenOrHasHiddenAncestor,
                  event.type == .flagsChanged, event.keyCode == 58 || event.keyCode == 61 else {
                pressed = nil
                return
            }
            let modifiers = event.modifierFlags.intersection([.option, .control, .shift, .command, .function])
            if modifiers == .option {
                if pressed == nil { pressed = (event.keyCode, event.timestamp) }
            } else {
                if modifiers.isEmpty, let pressed, pressed.keyCode == event.keyCode,
                   event.timestamp - pressed.timestamp <= 0.35 {
                    summon?()
                }
                pressed = nil
            }
        }
    }
}

private struct PixelCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let notch = min(6, rect.width / 2, rect.height / 2)
        let x = rect.minX
        let y = rect.minY
        let right = rect.maxX
        let bottom = rect.maxY
        var path = Path()
        path.addLines([
            CGPoint(x: x + notch, y: y), CGPoint(x: right - notch, y: y),
            CGPoint(x: right - notch, y: y + notch), CGPoint(x: right, y: y + notch),
            CGPoint(x: right, y: bottom - notch), CGPoint(x: right - notch, y: bottom - notch),
            CGPoint(x: right - notch, y: bottom), CGPoint(x: x + notch, y: bottom),
            CGPoint(x: x + notch, y: bottom - notch), CGPoint(x: x, y: bottom - notch),
            CGPoint(x: x, y: y + notch), CGPoint(x: x + notch, y: y + notch),
        ])
        path.closeSubpath()
        return path
    }
}
