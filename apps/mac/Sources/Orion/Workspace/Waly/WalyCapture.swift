import AppKit
import OrionAppCore
import WebKit

/// How a pane takes a picture of a circled spot, and says what's there.
/// The rect is in workspace coordinates; each pane converts it to its own.
struct WalyPaneCapture {
    var screenID: (@MainActor (CGPoint) async -> String?)? = nil
    let capture: @MainActor (CGRect) async -> (png: Data?, detail: String?)
}

/// A pane's latest on-screen frame (workspace coordinates), shared with its capture
/// closure without the closure holding the view (or the model) itself.
@MainActor
final class WalyFrameBox {
    var rect: CGRect = .zero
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
    static func circles(for strokes: [[CGPoint]], model: WorkspaceModel) async -> [(circle: WalyCircle, png: Data?)] {
        var result: [(circle: WalyCircle, png: Data?)] = []
        for stroke in strokes {
            let rect = bounds(of: stroke)
            let centre = CGPoint(x: rect.midX, y: rect.midY)
            guard let tool = pane(at: centre, model: model) else {
                WalyDebugLog.write("circle missed every pane: stroke=\(describe(rect)) panes=\(describe(model))")
                continue
            }
            let screenID = await model.captures[tool]?.screenID?(centre)
            let captured = await model.captures[tool]?.capture(rect) ?? (png: nil, detail: nil)
            WalyDebugLog.write("circle on \(tool.rawValue): stroke=\(describe(rect)) registered=\(model.captures[tool] != nil) detail=\(captured.detail ?? "none") picture=\(captured.png?.count ?? 0)B")
            result.append((WalyCircle(tool: tool, detail: captured.detail ?? (screenID == nil ? nil : "design screen"),
                                      screenID: screenID), captured.png))
        }
        return result
    }

    /// Nothing was circled, but you said "this": what the wand was resting on when you tapped ⌥.
    /// The area around the point gives the picture; the point itself names the element.
    @MainActor
    static func pointed(at point: CGPoint, model: WorkspaceModel) async -> (circle: WalyCircle, png: Data?)? {
        guard let tool = pane(at: point, model: model), let capture = model.captures[tool] else {
            WalyDebugLog.write("pointer fallback found no pane at \(Int(point.x)),\(Int(point.y)) panes=\(describe(model))")
            return nil
        }
        let captured = await capture.capture(pointerArea(around: point))
        WalyDebugLog.write("pointer on \(tool.rawValue) at \(Int(point.x)),\(Int(point.y)): detail=\(captured.detail ?? "none")")
        guard captured.detail != nil || captured.png != nil else { return nil }
        return (WalyCircle(tool: tool, detail: captured.detail), captured.png)
    }

    /// A small picture around the wand; its centre is the wand itself.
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
}
