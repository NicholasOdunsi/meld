import CoreGraphics

/// Where the workspace tab bar sits, and how far content must clear it.
///
/// The bar is drawn over the window (the title bar is transparent and full-size),
/// so it does not take a row of its own. `safeAreaTop` is the system inset: the
/// title bar, or the menu bar while it is showing in full screen. Content is
/// already laid out below that inset; `contentPadding` is the extra space the
/// bar still needs so panes start under it.
public struct WorkspaceTopBarLayout: Equatable, Sendable {
    /// Distance from the top of the window to the tab bar.
    public var barTop: CGFloat
    /// Extra top padding inside a view that is already below `safeAreaTop`.
    public var contentPadding: CGFloat

    public init(barTop: CGFloat, contentPadding: CGFloat) {
        self.barTop = barTop
        self.contentPadding = contentPadding
    }

    /// How far the menu bar and the full-screen title-bar window cover a window, from its top.
    /// In full screen only the sliding title-bar window counts: the screen's usable area keeps
    /// reserving the menu bar even while it's hidden, which left an empty band above the tabs.
    /// `overlays` are the full-screen title-bar windows' frames (bottom-left origin).
    public static func chromeCover(windowTop: CGFloat, usableTop: CGFloat, isFullScreen: Bool,
                                   overlays: [CGRect]) -> CGFloat {
        var covered = isFullScreen ? 0 : max(0, windowTop - usableTop)
        for frame in overlays {
            let topGap = windowTop - frame.maxY
            let overlap = windowTop - frame.minY
            guard topGap < 80, topGap > -2, overlap > covered else { continue }
            covered = overlap
        }
        return max(0, covered)
    }

    /// `fullscreenChrome` is how far the menu bar and the traffic-light bar
    /// cover a full-screen window, measured from its top. It is 0 while that
    /// chrome is hidden. A windowed title bar is transparent, so the strip
    /// shares it and content only moves when the strip is taller.
    public static func make(
        safeAreaTop: CGFloat,
        barHeight: CGFloat,
        isFullScreen: Bool,
        fullscreenChrome: CGFloat = 0
    ) -> WorkspaceTopBarLayout {
        let bar = max(0, barHeight)
        let safe = max(0, safeAreaTop)
        if isFullScreen {
            let barTop = max(0, fullscreenChrome)
            let contentTop = barTop + bar
            return WorkspaceTopBarLayout(barTop: barTop, contentPadding: max(0, contentTop - safe))
        }
        return WorkspaceTopBarLayout(barTop: 0, contentPadding: max(0, bar - safe))
    }

    /// Top of the content, measured from the top of the window.
    public func contentTop(safeAreaTop: CGFloat) -> CGFloat {
        max(0, safeAreaTop) + contentPadding
    }
}
