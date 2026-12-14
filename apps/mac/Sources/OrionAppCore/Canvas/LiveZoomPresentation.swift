import CoreGraphics
import Foundation

/// What stands in for a live page while the canvas zoom is moving, and once it has settled.
///
/// The page always lays out at its CSS size. Zoom only scales that picture. While the camera is
/// still changing, a still scales with it. Once the zoom has been still, the live page comes back
/// at that same layout, drawn sharply at the new scale.
public enum LivePageRenderMode: Equatable, Sendable {
    /// A still of the page, scaled with the camera. No layout.
    case snapshot
    /// The live page, laid out at CSS size and scaled to the camera.
    case live
}

/// Decides when a zoom is still moving and when the live page may show again.
public struct LiveZoomPresentation: Equatable, Sendable {
    /// How long the zoom must sit still before the live page replaces the still.
    public static let settleDelay: TimeInterval = 0.15

    public private(set) var mode: LivePageRenderMode = .live
    public private(set) var zoom: Double = 1
    /// When the latest zoom change was noted. Nil until the zoom has moved once.
    public private(set) var changedAt: TimeInterval?
    private var hasZoom = false

    public init() {}

    /// Records the camera zoom at `now` (seconds). The first value settles the page; a later
    /// change covers it with a still until `settleDelay` has passed.
    /// Returns true when the zoom actually moved.
    @discardableResult
    public mutating func note(zoom: Double, at now: TimeInterval) -> Bool {
        guard zoom.isFinite else { return false }
        if !hasZoom {
            self.zoom = zoom
            hasZoom = true
            mode = .live
            return false
        }
        guard abs(zoom - self.zoom) > 0.000_001 else { return false }
        self.zoom = zoom
        changedAt = now
        mode = .snapshot
        return true
    }

    /// Shows the live page once the last change is at least `settleDelay` old.
    public mutating func settle(at now: TimeInterval) {
        guard mode == .snapshot, let changedAt, now - changedAt >= Self.settleDelay else { return }
        mode = .live
    }

    /// The web view's layout size: the on-screen box divided back out by the visual scale,
    /// so the CSS size stays put at every zoom.
    public static func layoutSize(visual: CGSize, zoom: Double) -> CGSize {
        let factor = zoom.isFinite ? max(zoom, 0.01) : 1
        let width = visual.width.isFinite ? visual.width / factor : 0
        let height = visual.height.isFinite ? visual.height / factor : 0
        return CGSize(width: width, height: height)
    }
}
