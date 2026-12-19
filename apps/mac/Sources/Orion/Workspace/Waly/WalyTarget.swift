import OrionAppCore
import WebKit

/// A target stays in its own coordinate space across board pans, zooms and
/// pane resizes. A live preview can also reflow or scroll independently.
enum WalyTarget: Equatable {
    case page(id: String, path: [Int], lastChild: Bool = false)
    case screen(id: String, elementID: String?, selection: ScreenCircle.Element.Bounds?)

    static func screen(id: String, circle: WalyCircle?) -> Self {
        let key = id.lowercased()
        return .screen(id: id, elementID: circle?.boardElementIDs[key],
                       selection: circle?.selections[key]?.elements.first?.bounds)
    }

    /// Read the observable board directly so SwiftUI follows every camera update.
    @MainActor
    func screenRect(store: BoardStore, stream: StreamSnapshot, pane: CGRect) -> CGRect? {
        guard case .screen(let id, let elementID, let selection) = self,
              let screen = WalyCapture.screenBox(id: id, store: store, stream: stream, elementID: elementID)
        else { return nil }
        let region = Self.region(selection, in: screen.box, viewport: screen.viewport)
        return Self.visible(store.camera.toView(region), in: pane)
    }

    @MainActor
    func pageRect(pane: CGRect) async -> CGRect? {
        guard case .page(let id, let path, let lastChild) = self, !pane.isEmpty,
              let page = CanvasCirclePages.activePage(id: id), let view = page.webView,
              let box = try? await view.callAsyncJavaScript("""
                let el = document.body;
                for (const i of path) el = el?.children[i];
                if (lastChild) el = el?.lastElementChild;
                if (!el || !el.checkVisibility()) return null;
                const r = el.getBoundingClientRect();
                return [r.x, r.y, r.width, r.height];
                """, arguments: ["path": path, "lastChild": lastChild], in: nil, contentWorld: .defaultClient) as? [Double],
              box.count == 4, box.allSatisfy(\.isFinite), CanvasCirclePages.activePage(id: id) === page
        else { return nil }
        let zoom = page.cssZoom
        let local = CGRect(x: page.frame.minX + box[0] * zoom, y: page.frame.minY + box[1] * zoom,
                           width: box[2] * zoom, height: box[3] * zoom).intersection(page.frame)
        return Self.visible(local, in: pane)
    }

    private static func visible(_ local: CGRect, in pane: CGRect) -> CGRect? {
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
