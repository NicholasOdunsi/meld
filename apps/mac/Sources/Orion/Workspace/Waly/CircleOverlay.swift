import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// While Waly listens, dragging draws a blue ink stroke around what "this" means.
/// WalyInputObserver handles the drag before AppKit dispatches it to the pane.
struct CircleOverlay: View {
    let controller: WalyController
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let strokes = controller.strokes
        let nib = controller.state == .pointing ? strokes.last?.last : nil
        let ink = OrionColorRole.focus.resolve(in: scheme)
        Canvas { context, _ in
            for stroke in strokes where stroke.count > 1 {
                let path = Self.inkPath(stroke)
                // A narrow outline keeps the ink legible over light and saturated pages.
                context.stroke(path, with: .color(OrionColor.black.color.opacity(0.45)),
                               style: Self.roundStroke(width: 6))
                context.stroke(path, with: .color(ink), style: Self.roundStroke(width: 2.5))
                context.stroke(path.trimmedPath(from: 0.06, to: 0.965), with: .color(ink),
                               style: Self.roundStroke(width: 4))
            }
            if let nib {
                let tip = Path(ellipseIn: CGRect(x: nib.x - 2.5, y: nib.y - 2.5, width: 5, height: 5))
                context.fill(tip, with: .color(ink))
            }
        }
        .opacity(controller.strokesFading ? 0 : 1)
        .animation(.easeOut(duration: 0.6), value: controller.strokesFading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static func roundStroke(width: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
    }

    /// Smooth the visible ink between samples; the original points still define the capture.
    private static func inkPath(_ points: [CGPoint]) -> Path {
        Path { path in
            guard let start = points.first, let end = points.last else { return }
            path.move(to: start)
            for (point, next) in zip(points.dropFirst(), points.dropFirst(2)) {
                let midpoint = CGPoint(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2)
                path.addQuadCurve(to: midpoint, control: point)
            }
            path.addLine(to: end)
        }
    }
}
