import CoreGraphics

/// Where the board is looked at from. Same maths as Excalidraw's appState:
/// view = (scene + scroll) × zoom.
public struct BoardCamera: Equatable, Sendable {
    public static let minZoom = 0.01
    public static let maxZoom = 30.0
    public static let zoomLadder: [Double] = [0.01, 0.05, 0.1, 0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 8, 16, 30]

    public var scrollX: Double
    public var scrollY: Double
    public private(set) var zoom: Double

    public init(scrollX: Double = 0, scrollY: Double = 0, zoom: Double = 1) {
        self.scrollX = scrollX
        self.scrollY = scrollY
        self.zoom = Self.clamp(zoom)
    }

    public static func clamp(_ zoom: Double) -> Double {
        guard zoom.isFinite else { return 1 }
        return min(maxZoom, max(minZoom, zoom))
    }

    public func toView(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (Double(point.x) + scrollX) * zoom, y: (Double(point.y) + scrollY) * zoom)
    }

    public func toScene(_ point: CGPoint) -> CGPoint {
        CGPoint(x: Double(point.x) / zoom - scrollX, y: Double(point.y) / zoom - scrollY)
    }

    public func toView(_ rect: CGRect) -> CGRect {
        CGRect(origin: toView(rect.origin), size: CGSize(width: Double(rect.width) * zoom, height: Double(rect.height) * zoom))
    }

    /// Moves the board with the fingers: a positive delta moves content right/down.
    public mutating func pan(by delta: CGSize) {
        scrollX += Double(delta.width) / zoom
        scrollY += Double(delta.height) / zoom
    }

    /// Zooms so the scene point under `anchor` (view coordinates) stays under it.
    public mutating func setZoom(_ value: Double, keeping anchor: CGPoint) {
        let scene = toScene(anchor)
        zoom = Self.clamp(value)
        scrollX = Double(anchor.x) / zoom - Double(scene.x)
        scrollY = Double(anchor.y) / zoom - Double(scene.y)
    }

    public static func nextZoom(after current: Double, zoomingIn: Bool) -> Double {
        if zoomingIn { return zoomLadder.first { $0 > current + 1e-9 } ?? maxZoom }
        return zoomLadder.last { $0 < current - 1e-9 } ?? minZoom
    }

    public func visibleSceneRect(viewSize: CGSize) -> CGRect {
        CGRect(origin: toScene(.zero), size: CGSize(width: Double(viewSize.width) / zoom, height: Double(viewSize.height) / zoom))
    }

    /// A camera that shows `rect` centred, never zoomed in past `maxZoom`.
    public static func fitting(_ rect: CGRect, in viewSize: CGSize, padding: Double = 48, maxZoom limit: Double = 1) -> BoardCamera {
        let width = Double(viewSize.width) - 2 * padding
        let height = Double(viewSize.height) - 2 * padding
        guard width > 0, height > 0, !rect.isNull, !rect.isInfinite else { return BoardCamera() }
        let zoom = clamp(min(limit, width / max(Double(rect.width), 1), height / max(Double(rect.height), 1)))
        return BoardCamera(
            scrollX: Double(viewSize.width) / (2 * zoom) - Double(rect.midX),
            scrollY: Double(viewSize.height) / (2 * zoom) - Double(rect.midY),
            zoom: zoom
        )
    }
}
