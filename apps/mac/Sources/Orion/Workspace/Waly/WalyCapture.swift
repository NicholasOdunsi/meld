import AppKit
import OrionAppCore
import WebKit

/// How a pane takes a picture of a circled spot, and says what's there.
/// The rect is in workspace coordinates; each pane converts it to its own.
struct WalyPaneCapture {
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

    /// One circle per stroke: the pane under the stroke's centre, its picture and detail.
    @MainActor
    static func circles(for strokes: [[CGPoint]], model: WorkspaceModel) async -> [(circle: WalyCircle, png: Data?)] {
        var result: [(circle: WalyCircle, png: Data?)] = []
        for stroke in strokes {
            let rect = bounds(of: stroke)
            let centre = CGPoint(x: rect.midX, y: rect.midY)
            guard let tool = model.panes.tools.first(where: { model.paneRects[$0]?.contains(centre) == true }) else { continue }
            let captured = await model.captures[tool]?.capture(rect) ?? (png: nil, detail: nil)
            result.append((WalyCircle(tool: tool, detail: captured.detail), captured.png))
        }
        return result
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

    /// Script for "what's under this point" in a web page: tag plus a short label.
    static let elementScript = """
    const e = document.elementFromPoint(x, y);
    if (!e) return null;
    const label = (e.getAttribute('aria-label') || e.innerText || e.getAttribute('alt') || '').trim().replace(/\\s+/g, ' ').slice(0, 60);
    return label ? `${e.tagName.toLowerCase()} “${label}”` : e.tagName.toLowerCase();
    """
}
