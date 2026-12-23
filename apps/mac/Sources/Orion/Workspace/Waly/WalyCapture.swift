import AppKit
import OrionAppCore
import WebKit

/// How a pane takes a picture of a circled spot, and says what's there.
/// The rect is in workspace coordinates; each pane converts it to its own.
struct WalyPaneCapture {
    var screenID: (@MainActor (CGPoint) async -> String?)? = nil
    var elementID: (@MainActor (CGRect, String) -> String?)? = nil
    var selection: (@MainActor (CGRect, String) async -> ScreenCircle?)? = nil
    let capture: @MainActor (CGRect) async -> (png: Data?, detail: String?)
}

/// A pane's latest on-screen frame (workspace coordinates), shared with its capture
/// closure without the closure holding the view (or the model) itself.
@MainActor @Observable
final class WalyFrameBox {
    var rect: CGRect = .zero
    /// The pane's anchor view, used to photograph the native board.
    weak var view: NSView?
}

/// A circle resolved to what was under it at the moment it was drawn.
struct WalyCapturedCircle {
    var circle: WalyCircle
    var png: Data?
    var things: [CircledThing]
    var taskID: String?
    var live: Bool
    var pageID: String?

    var mark: WalyElementEditor.Mark? {
        guard let thing = things.first else { return nil }
        return .init(thing: thing, taskID: taskID, live: live, pageID: pageID)
    }
}

enum WalyCapture {
    static func bounds(of stroke: [CGPoint]) -> CGRect {
        guard let first = stroke.first else { return .null }
        return stroke.dropFirst().reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    @MainActor
    static func browser(_ page: WebPage, rect: CGRect, frame: CGRect) async -> (png: Data?, detail: String?) {
        let local = rect.offsetBy(dx: -frame.minX, dy: -frame.minY)
            .intersection(CGRect(origin: .zero, size: frame.size))
        guard !local.isNull, local.width > 2, local.height > 2 else {
            WalyDebugLog.write("browser capture outside the page: rect=\(describe(rect)) page=\(describe(frame))")
            return (nil, nil)
        }
        let detail: String?
        do {
            detail = try await page.callJavaScript(elementScript, arguments: ["x": local.midX, "y": local.midY]) as? String
        } catch {
            WalyDebugLog.write("browser element lookup failed: \(error.localizedDescription)")
            detail = nil
        }
        let image = try? await page.exported(as: .image(region: .rect(local)))
        return (image.flatMap(png), detail)
    }

    /// One circle per stroke: the pane under the stroke's centre, its picture and detail.
    @MainActor
    static func circles(for strokes: [[CGPoint]], model: WorkspaceModel) async -> [(circle: WalyCircle, png: Data?, things: [CircledThing], taskID: String?, live: Bool, pageID: String?)] {
        var result: [(circle: WalyCircle, png: Data?, things: [CircledThing], taskID: String?, live: Bool, pageID: String?)] = []
        for stroke in strokes {
            let rect = bounds(of: stroke)
            let centre = CGPoint(x: rect.midX, y: rect.midY)
            guard let tool = pane(at: centre, model: model) else {
                WalyDebugLog.write("circle missed every pane: stroke=\(describe(rect)) panes=\(describe(model))")
                continue
            }
            WalyCircleContext.current = ([], nil, false, nil)
            let screenID = await model.captures[tool]?.screenID?(centre)
            let captured = await model.captures[tool]?.capture(rect) ?? (png: nil, detail: nil)
            let context = WalyCircleContext.current
            let resolved = screenIDs(of: context.things)
            let ids = resolved.isEmpty ? (screenID.map { [$0] } ?? []) : resolved
            WalyDebugLog.write("circle on \(tool.rawValue): stroke=\(describe(rect)) registered=\(model.captures[tool] != nil) detail=\(captured.detail ?? "none") picture=\(captured.png?.count ?? 0)B")
            var circle = WalyCircle(tool: tool, detail: captured.detail ?? (ids.isEmpty ? nil : "design screen"),
                                    screenID: ids.first, screenIDs: ids)
            for id in ids {
                circle.boardElementIDs[id.lowercased()] = model.captures[tool]?.elementID?(rect, id)
                let hit = await model.captures[tool]?.selection?(rect, id)
                circle.selections[id.lowercased()] = ScreenCircle(
                    elements: hit?.elements ?? [], jpeg: captured.png.flatMap(thumbnail) ?? hit?.jpeg)
            }
            result.append((circle: circle,
                           png: captured.png, things: context.things, taskID: context.taskID, live: context.live, pageID: context.pageID))
        }
        return result
    }

    /// Nothing was circled, but you said "this": what the pointer was resting on when you tapped ⌥.
    /// The area around the point gives the picture; the point itself names the element.
    @MainActor
    static func pointed(at point: CGPoint, model: WorkspaceModel) async -> (circle: WalyCircle, png: Data?)? {
        guard let tool = pane(at: point, model: model), let capture = model.captures[tool] else {
            WalyDebugLog.write("pointer fallback found no pane at \(Int(point.x)),\(Int(point.y)) panes=\(describe(model))")
            return nil
        }
        let captured = await capture.capture(pointerArea(around: point))
        let screenID = await capture.screenID?(point)
        let fromThings = tool == .canvas ? screenIDs(of: WalyCircleContext.current.things) : []
        let ids = screenID.map { [$0] } ?? fromThings
        WalyDebugLog.write("pointer on \(tool.rawValue) at \(Int(point.x)),\(Int(point.y)): detail=\(captured.detail ?? "none")")
        guard captured.detail != nil || captured.png != nil || !ids.isEmpty else { return nil }
        let detail = captured.detail ?? (ids.isEmpty ? nil : "design screen")
        var circle = WalyCircle(tool: tool, detail: detail, screenID: ids.first, screenIDs: ids)
        for id in ids {
            circle.boardElementIDs[id.lowercased()] = capture.elementID?(pointerArea(around: point), id)
            let hit = await capture.selection?(pointerArea(around: point), id)
            circle.selections[id.lowercased()] = ScreenCircle(
                elements: hit?.elements ?? [], jpeg: captured.png.flatMap(thumbnail) ?? hit?.jpeg)
        }
        return (circle, captured.png)
    }

    /// A small picture around the pointer; its centre is the pointer itself.
    static func pointerArea(around point: CGPoint) -> CGRect {
        CGRect(x: point.x - 90, y: point.y - 50, width: 180, height: 100)
    }

    @MainActor
    static func pane(at point: CGPoint, model: WorkspaceModel) -> WorkspaceTool? {
        model.panes.tools.first { model.paneRects[$0]?.contains(point) == true }
    }

    private static func describe(_ rect: CGRect) -> String {
        "\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height))"
    }

    @MainActor
    private static func describe(_ model: WorkspaceModel) -> String {
        model.panes.tools.map { "\($0.rawValue)@\(model.paneRects[$0].map(describe) ?? "unmeasured")" }.joined(separator: " ")
    }

    /// Picture of part of a WKWebView. `local` is in the web view's own coordinates (top-left origin).
    @MainActor
    static func snapshot(_ webView: WKWebView, local: CGRect) async -> Data? {
        let clipped = local.intersection(webView.bounds)
        guard !clipped.isNull, clipped.width > 2, clipped.height > 2 else { return nil }
        let configuration = WKSnapshotConfiguration()
        configuration.rect = clipped
        guard let image = try? await webView.takeSnapshot(configuration: configuration) else { return nil }
        return png(image)
    }

    /// Image data as PNG: passed through when it already is, converted otherwise.
    static func png(_ data: Data) -> Data? {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return data }
        return NSImage(data: data).flatMap(png)
    }

    static func png(_ image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    /// Prefer the enclosing control when the hit lands on its icon or text.
    static let elementScript = """
    const hit = document.elementFromPoint(x, y);
    if (!hit) return null;
    const e = hit.closest('button, a[href], input, select, textarea, [role="button"], [role="link"]') || hit;
    const kind = e.getAttribute('role') || e.tagName.toLowerCase();
    const labelledBy = (e.getAttribute('aria-labelledby') || '').split(/\\s+/)
        .map(id => document.getElementById(id)?.textContent || '').join(' ').trim();
    const label = (e.getAttribute('aria-label') || labelledBy || e.innerText || e.getAttribute('alt')
        || e.querySelector('img[alt]')?.getAttribute('alt') || e.getAttribute('title') || '')
        .trim().replace(/\\s+/g, ' ').slice(0, 60);
    return label ? `${kind} “${label}”` : kind;
    """

    /// The design screen under a workspace point, matching the web `screenAt` (the id after `ds-`).
    @MainActor
    static func nativeScreenID(at point: CGPoint, pane: CGRect, frame: FrameModel) -> String? {
        guard let store = board(in: frame) else { return nil }
        let scene = store.camera.toScene(CGPoint(x: point.x - pane.minX, y: point.y - pane.minY))
        let flows = frame.visibleStream?.flows ?? []
        let screens = frame.visibleStream?.screens ?? []
        for element in store.elements.reversed() where !element.isDeleted && element.kind == .embeddable {
            let box = BoardGeometry.box(of: element)
            guard contains(scene, box) else { continue }
            if BoardFactory.flowID(fromLink: element.link) != nil {
                return FlowCards.designScreenID(of: element, at: scene, flows: flows, screens: screens)
            }
            guard let id = BoardFactory.screenID(fromLink: element.link), id.hasPrefix("ds-") else { continue }
            return String(id.dropFirst(3))
        }
        return nil
    }

    /// Names what a circle on the native board covers, and photographs that spot.
    @MainActor
    static func nativeCircle(in workspace: CGRect, pane: CGRect, frame: FrameModel, anchor: NSView?) async -> (png: Data?, detail: String?) {
        let local = workspace.offsetBy(dx: -pane.minX, dy: -pane.minY)
        guard let store = board(in: frame) else {
            WalyCircleContext.current = ([], nil, false, nil)
            return (anchor.flatMap { snapshotVisible($0, local: local) }, nil)
        }
        let elements = store.elements
        let scene = sceneRect(local, camera: store.camera)
        let stream = frame.visibleStream
        var things = FlowCards.resolve(
            BoardCircle.shapes(in: scene, elements: elements),
            in: scene, elements: elements, flows: stream?.flows ?? [], screens: stream?.screens ?? [])
        var pageShot: Data?
        var taskID: String?
        var live = false
        var pageID: String?
        if let page = CanvasCirclePages.hit(at: CGPoint(x: local.midX, y: local.midY)) {
            let css = scaled(local, from: page.frame, by: page.cssZoom)
            if let top = await pageHits(in: page.webView, rect: css).first {
                let located = await sourceText(for: top.path, webView: page.webView, taskID: page.taskID, frame: frame)
                let src = located ?? top.src.flatMap { value in
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed.isEmpty ? nil : trimmed
                }
                let words = pageWords(tag: top.tag, label: top.label)
                things.removeAll {
                    drops($0, elementID: page.elementID, taskID: page.taskID,
                          closesStarPreview: page.closesStarPreview, elements: elements)
                }
                things.insert(CircledThing(kind: .pageElement(path: top.path, src: src), description: words), at: 0)
                pageID = page.elementID
                taskID = page.taskID
                live = page.taskID == nil
            }
            let shot = scaled(local, from: page.frame, by: page.snapshotScale)
            pageShot = await snapshot(page.webView, local: shot)
        }
        let detail = detail(of: things, screens: frame.visibleStream?.screens ?? [])
        let png = pageShot ?? anchor.flatMap { snapshotVisible($0, local: local) }
        WalyCircleContext.current = (things, taskID, live, pageID)
        return (png, detail)
    }

    @MainActor
    static func board(in frame: FrameModel) -> BoardStore? {
        guard let roomID = frame.visibleStream?.roomID else { return nil }
        return frame.boardStore(for: roomID)
    }

    static func sceneRect(_ view: CGRect, camera: BoardCamera) -> CGRect {
        let origin = camera.toScene(view.origin)
        let zoom = camera.zoom
        guard zoom > 0 else { return .null }
        return CGRect(x: origin.x, y: origin.y, width: Double(view.width) / zoom, height: Double(view.height) / zoom)
    }

    /// View points of `view` with `frame`'s origin removed, then divided by `zoom` (page CSS pixels when `zoom` is the camera zoom).
    static func scaled(_ view: CGRect, from frame: CGRect, by zoom: Double) -> CGRect {
        let scale = max(zoom, 0.01)
        return CGRect(
            x: (view.minX - frame.minX) / scale, y: (view.minY - frame.minY) / scale,
            width: view.width / scale, height: view.height / scale
        )
    }

    private static func contains(_ point: CGPoint, _ rect: CGRect) -> Bool {
        rect.width > 0 && rect.height > 0 && point.x >= rect.minX && point.x <= rect.maxX
            && point.y >= rect.minY && point.y <= rect.maxY
    }

    @MainActor
    private static func pageHits(in webView: WKWebView, rect: CGRect) async -> [PageHit] {
        guard rect.width > 0, rect.height > 0, rect.minX.isFinite, rect.minY.isFinite else { return [] }
        let payload: [String: Double] = [
            "x": Double(rect.minX), "y": Double(rect.minY), "width": Double(rect.width), "height": Double(rect.height),
        ]
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return [] }
        let script = """
        (() => {
          const rect = \(json);
          const bridge = window.__orionPreviewEdit;
          const hits = bridge && bridge.elementsIn ? bridge.elementsIn(rect) : [];
          const root = document.body;
          const at = (path) => {
            let node = root;
            for (const index of path) node = node && node.children ? node.children[index] : null;
            return node;
          };
          return JSON.stringify(hits.map((hit) => {
            const node = at(hit.path);
            const src = node && node.getAttribute ? node.getAttribute("data-orion-src") : null;
            return Object.assign({}, hit, { src: src || null });
          }));
        })()
        """
        guard let text = try? await webView.evaluateJavaScript(script) as? String,
              let raw = text.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([PageHit].self, from: raw)) ?? []
    }

    /// Selects the element on the build preview that is already being edited, so its source can be named.
    @MainActor
    private static func sourceText(for path: [Int], webView: WKWebView, taskID: String?, frame: FrameModel) async -> String? {
        guard let taskID, frame.previewEditor.starID?.lowercased() == taskID.lowercased(),
              let current = PreviewPageRegistry.current as? CanvasLivePreview.Navigation,
              current.webView === webView,
              let source = await frame.previewEditor.source(forPath: path) else { return nil }
        return "\(source.file):\(source.line):\(source.column)"
    }

    private static func pageWords(tag: String, label: String) -> String {
        let text = String(label.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(60))
        let kind = String(tag.prefix(40))
        guard !text.isEmpty else { return kind.isEmpty ? "element" : kind }
        return "\(kind) \u{201C}\(text)\u{201D}"
    }

    private static func drops(
        _ thing: CircledThing, elementID: String, taskID: String?, closesStarPreview: Bool, elements: [BoardElement]
    ) -> Bool {
        switch thing.kind {
        case .shape(let id): return id == elementID
        case .screen(let id):
            guard let element = elements.first(where: { $0.id == elementID }) else { return false }
            return BoardFactory.screenID(fromLink: element.link) == id
        case .starPreview(let starred):
            guard closesStarPreview, let taskID else { return false }
            return starred.lowercased() == taskID.lowercased()
        case .pageElement: return false
        }
    }

    /// Design screen ids named by the circle, `ds-` stripped, first occurrence kept.
    private static func screenIDs(of things: [CircledThing]) -> [String] {
        var ids: [String] = []
        var seen = Set<String>()
        for thing in things {
            guard case .screen(let id) = thing.kind else { continue }
            let raw = id.hasPrefix("ds-") ? String(id.dropFirst(3)) : id
            guard !raw.isEmpty, seen.insert(raw.lowercased()).inserted else { continue }
            ids.append(raw)
        }
        return ids
    }

    /// Up to three descriptions. A screen uses its stream name when the board element has none.
    private static func detail(of things: [CircledThing], screens: [StreamScreen]) -> String? {
        let lines = things.prefix(3).map { words($0, screens: screens) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }
        return lines.joined(separator: "; ")
    }

    private static func words(_ thing: CircledThing, screens: [StreamScreen]) -> String {
        guard case .screen(let id) = thing.kind else { return thing.description }
        let raw = id.hasPrefix("ds-") ? String(id.dropFirst(3)) : id
        let name = screens.first { $0.id.caseInsensitiveCompare(raw) == .orderedSame }?.name
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { return thing.description }
        return "the screen \u{201C}\(name)\u{201D}"
    }

    /// The pane's on-screen pixels. Used when the circle is not over a live page.
    @MainActor
    static func snapshotVisible(_ anchor: NSView, local: CGRect) -> Data? {
        guard let content = anchor.window?.contentView else { return nil }
        let clipped = local.intersection(anchor.bounds)
        guard clipped.width > 2, clipped.height > 2 else { return nil }
        let rect = content.convert(clipped, from: anchor)
        guard rect.width > 2, rect.height > 2,
              let bitmap = content.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        content.cacheDisplay(in: rect, to: bitmap)
        let image = NSImage(size: rect.size)
        image.addRepresentation(bitmap)
        return png(image)
    }
}

private struct PageHit: Decodable {
    var path: [Int]
    var tag: String
    var label: String
    var coverage: Double
    var src: String?
}

/// Set by `nativeCircle` and read by `circles` on the same turn. Browser captures leave it empty.
@MainActor
private enum WalyCircleContext {
    static var current: (things: [CircledThing], taskID: String?, live: Bool, pageID: String?) = ([], nil, false, nil)
}
