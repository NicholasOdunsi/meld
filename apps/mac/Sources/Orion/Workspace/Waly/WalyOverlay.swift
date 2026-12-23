import OrionAppCore
import SwiftUI

/// Keep camera observations local to the overlay. Only live DOM elements
/// need asynchronous measurements. Never reuse a previous target's frame.
struct WalyOverlay: View {
    let model: WorkspaceModel
    let frame: FrameModel
    let waly: WalyController
    let bounds: CGSize
    let canvas: WalyFrameBox
    let showsActions: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var measuredPage: WalyTarget?
    @State private var pageRect: CGRect?

    private var visibleTarget: CGRect? {
        guard model.panes.tools.contains(.canvas), let target = waly.trackedTarget else { return nil }
        switch target {
        case .screen:
            guard let store = WalyCapture.board(in: frame), let stream = frame.visibleStream else { return nil }
            return target.screenRect(store: store, stream: stream, pane: canvas.rect)
        case .page:
            return measuredPage == target ? pageRect : nil
        }
    }

    private var livePage: WalyTarget? {
        guard model.panes.tools.contains(.canvas), case .page = waly.trackedTarget else { return nil }
        return waly.trackedTarget
    }

    var body: some View {
        let target = livePage
        let placement = WalyPlacement(target: visibleTarget, tracking: waly.trackedTarget != nil,
                                      fallback: waly.anchor, bounds: bounds)
        ZStack(alignment: .topLeading) {
            if !showsActions, placement.target != nil {
                WalyFigure(expression: waly.expression,
                           paused: WalyCapsuleLayout.pausesBloom(state: waly.state, busy: waly.jobs.running.contains { $0.tool != "done" }))
                    .offset(x: placement.origin.x, y: placement.origin.y)
            }
            if showsActions, !waly.state.isListening, bounds.width > 0 {
                WalyActionLayer(model: model, frame: frame, waly: waly, bounds: bounds, placement: placement)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: target) {
            measuredPage = nil
            pageRect = nil
            guard let target else { return }
            while !Task.isCancelled {
                let rect = await target.pageRect(pane: canvas.rect)
                guard !Task.isCancelled else { return }
                if rect != pageRect {
                    let smooth = !reduceMotion && pageRect != nil && rect != nil
                    withAnimation(smooth ? .linear(duration: 1 / 30) : nil) {
                        measuredPage = target
                        pageRect = rect
                    }
                }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }
}

struct WalyPlacement {
    let target: CGRect?
    let origin: CGPoint

    init(target: CGRect?, tracking: Bool, fallback: CGPoint, bounds: CGSize) {
        self.target = target
        // Park in the workspace corner while the tracked element is missing.
        let anchor = target.map { CGPoint(x: $0.maxX, y: $0.minY) } ?? (tracking ? .zero : fallback)
        origin = WalyFigure.origin(at: anchor, in: bounds)
    }

    func bubbleOrigin(size: CGSize, in bounds: CGSize) -> CGPoint {
        let face = CGRect(origin: origin, size: CGSize(width: WalyFigure.side, height: WalyFigure.side))
        let area = target.map { face.union($0) } ?? face
        let gap: CGFloat = 4
        let x = min(max(0, face.maxX - size.width), max(0, bounds.width - size.width))
        let y = min(face.minY, max(0, bounds.height - size.height))
        let candidates = [
            CGPoint(x: area.maxX + gap, y: y),
            CGPoint(x: area.minX - size.width - gap, y: y),
            CGPoint(x: x, y: area.minY - size.height - gap),
            CGPoint(x: x, y: area.maxY + gap),
            CGPoint(x: face.minX - size.width - gap, y: y),
            .zero,
            CGPoint(x: bounds.width - size.width, y: 0),
            CGPoint(x: 0, y: bounds.height - size.height),
            CGPoint(x: bounds.width - size.width, y: bounds.height - size.height),
        ]
        let workspace = CGRect(origin: .zero, size: bounds)
        for point in candidates {
            let rect = CGRect(origin: point, size: size)
            if workspace.contains(rect), !face.intersects(rect), target?.intersects(rect) != true { return point }
        }
        // A viewport-sized screen can leave no exterior space. Keep controls
        // reachable on the edge opposite the face in that case.
        return CGPoint(x: face.midX > bounds.width / 2 ? 0 : max(0, bounds.width - size.width), y: y)
    }
}

/// SwiftUI measures the actual reply before the first placement, including
/// when an action or a longer result replaces the previous reply.
struct WalyBubbleLayout: Layout {
    let placement: WalyPlacement
    let workspace: CGSize

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        workspace
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            let point = placement.bubbleOrigin(size: size, in: workspace)
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                       anchor: .topLeading, proposal: ProposedViewSize(size))
        }
    }
}
