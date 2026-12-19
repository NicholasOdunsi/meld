import OrionAppCore
import WebKit

/// A target stays in its own coordinate space across board pans, zooms and
/// pane resizes. A live preview can also reflow or scroll independently.
enum WalyTarget: Equatable {
    case page(id: String, path: [Int])
    case screen(id: String, selection: ScreenCircle.Element.Bounds?)

    @MainActor
    func rect(in frame: FrameModel, pane: CGRect) async -> CGRect? {
        guard !pane.isEmpty else { return nil }
        let local: CGRect
        switch self {
        case .page(let id, let path):
            guard let page = CanvasCirclePages.activePage(id: id), let view = page.webView,
                  let box = try? await view.callAsyncJavaScript("""
                    let el = document.body;
                    for (const i of path) el = el?.children[i];
                    if (!el) return null;
                    const r = el.getBoundingClientRect();
                    return [r.x, r.y, r.width, r.height];
                    """, arguments: ["path": path], in: nil, contentWorld: .defaultClient) as? [Double],
                  box.count == 4, box.allSatisfy(\.isFinite) else { return nil }
            let zoom = page.cssZoom
            local = CGRect(x: page.frame.minX + box[0] * zoom, y: page.frame.minY + box[1] * zoom,
                           width: box[2] * zoom, height: box[3] * zoom).intersection(page.frame)
        case .screen(let id, let selection):
            guard let store = WalyCapture.board(in: frame), let stream = frame.visibleStream,
                  let screen = WalyCapture.screenBox(id: id, store: store, stream: stream) else { return nil }
            local = store.camera.toView(Self.region(selection, in: screen.box, viewport: screen.viewport))
        }
        let visible = local.offsetBy(dx: pane.minX, dy: pane.minY).intersection(pane)
        return visible.isEmpty ? nil : visible
    }

    static func region(_ selection: ScreenCircle.Element.Bounds?, in box: CGRect, viewport: CGSize) -> CGRect {
        guard let b = selection, viewport.width > 0, viewport.height > 0 else { return box }
        let sx = box.width / viewport.width, sy = box.height / viewport.height
        return CGRect(x: box.minX + b.x * sx, y: box.minY + b.y * sy,
                      width: b.width * sx, height: b.height * sy)
    }
}
