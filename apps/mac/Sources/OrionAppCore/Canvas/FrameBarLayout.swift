import CoreGraphics
import Foundation

/// How much of a screen or flow card's header fits at the current zoom.
///
/// The bar is drawn in view points, so it stays one size on screen (the same idea as Onlook's
/// counter-scaled frame chrome). This decides which pieces fit in the frame's on-screen width,
/// and when the bar would be larger than the frame or would cover the frame above it.
public struct FrameBarLayout: Equatable, Sendable {
    public enum Density: Equatable, Sendable {
        /// Name and the full controls, including labels.
        case full
        /// Name plus icon controls, while the card is hovered or selected.
        case nameWithControls
        /// The name alone.
        case compact
    }

    /// Onlook hides chrome below this zoom unless the frame is selected.
    public static let minimumZoom = 0.18
    /// On-screen width below which the bar hides unless the card is selected.
    public static let minimumScreenWidth: CGFloat = 64
    /// At least this wide, the bar can hold the name and the labelled controls. Onlook's compact floor.
    public static let fullWidth: CGFloat = 300
    /// A hovered or selected card at least this wide keeps icon controls (‹, Edit, ▶). Narrower, only the name.
    public static let controlsWidth: CGFloat = 96
    /// Screen points the bar needs above the frame so it doesn't land on the frame above it.
    public static let minimumClearance: CGFloat = 32

    public var hidden: Bool
    public var density: Density
    /// Play, edit, and see-full-flow. Off unless the card is hovered or selected, and the density has room.
    public var showsControls: Bool

    public init(hidden: Bool, density: Density, showsControls: Bool) {
        self.hidden = hidden
        self.density = density
        self.showsControls = showsControls
    }

    /// `screenWidth` and `clearance` are screen points. `clearance` is the free space above the frame;
    /// pass `.infinity` when nothing is above it.
    public static func decide(
        screenWidth: CGFloat, zoom: Double, hovered: Bool, selected: Bool, clearance: CGFloat
    ) -> FrameBarLayout {
        let width = screenWidth.isFinite ? screenWidth : 0
        let scale = zoom.isFinite ? zoom : 0
        // `.infinity` means nothing sits above the frame, so there is room. NaN is treated as none.
        let room = clearance.isNaN ? 0 : clearance
        let held = hovered || selected
        let tooSmall = scale < minimumZoom || width < minimumScreenWidth
        if room < minimumClearance || (tooSmall && !selected) {
            return FrameBarLayout(hidden: true, density: .compact, showsControls: false)
        }
        let density: Density
        if width >= fullWidth {
            density = .full
        } else if held && width >= controlsWidth {
            density = .nameWithControls
        } else {
            density = .compact
        }
        let showsControls = density != .compact && held
        return FrameBarLayout(hidden: false, density: density, showsControls: showsControls)
    }

    /// Screen points from `box`'s top edge up to the nearest rect above it that shares its column.
    /// `.infinity` when nothing sits above. A rect that overlaps `box` vertically is not above it.
    public static func clearanceAbove(_ box: CGRect, among others: [CGRect]) -> CGFloat {
        guard box.width.isFinite, box.height.isFinite else { return 0 }
        var best = CGFloat.infinity
        for other in others {
            guard other.width.isFinite, other.height.isFinite, other.width > 0, other.height > 0 else { continue }
            let gap = box.minY - other.maxY
            guard gap >= -0.5 else { continue }
            let sharesColumn = other.maxX > box.minX + 0.5 && other.minX < box.maxX - 0.5
            guard sharesColumn else { continue }
            best = min(best, max(gap, 0))
        }
        return best
    }
}
