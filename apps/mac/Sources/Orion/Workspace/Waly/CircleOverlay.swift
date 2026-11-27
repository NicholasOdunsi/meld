import OrionDesignSystem
import SwiftUI

/// While Waly listens, dragging draws an Orion blue trail around what "this" means.
/// It only takes the mouse while listening; otherwise clicks go to the panes.
struct CircleOverlay: View {
    let controller: WalyController
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let listening = controller.state == .listening || controller.state == .pointing
        Canvas { context, _ in
            for stroke in controller.strokes where stroke.count > 1 {
                var path = Path()
                path.addLines(stroke)
                context.stroke(path, with: .color(OrionColorRole.focus.resolve(in: scheme)),
                               style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
        }
        .opacity(controller.strokesFading ? 0 : 1)
        .animation(.easeOut(duration: 0.6), value: controller.strokesFading)
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .named(WorkspaceToolDrag.coordinateSpace))
                .onChanged { value in
                    if controller.state == .listening { controller.beginStroke(at: value.startLocation) }
                    controller.extendStroke(to: value.location)
                }
                .onEnded { _ in controller.endStroke() },
            including: listening ? .all : .none
        )
        .allowsHitTesting(listening)
        .accessibilityHidden(true)
    }
}
