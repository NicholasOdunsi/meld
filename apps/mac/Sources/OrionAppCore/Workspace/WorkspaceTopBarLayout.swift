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

    /// In full screen the strip never moves: the menu bar and traffic lights
    /// slide in *over* it, as they do over any full-screen app, and slide away
    /// again. The frame ignores the top safe area there, so the panes start a
    /// fixed `barHeight` from the top whether or not that chrome is showing.
    /// A windowed title bar is transparent, so the strip shares it and content
    /// only moves when the strip is taller.
    public static func make(
        safeAreaTop: CGFloat,
        barHeight: CGFloat,
        isFullScreen: Bool
    ) -> WorkspaceTopBarLayout {
        let bar = max(0, barHeight)
        if isFullScreen {
            return WorkspaceTopBarLayout(barTop: 0, contentPadding: bar)
        }
        return WorkspaceTopBarLayout(barTop: 0, contentPadding: max(0, bar - max(0, safeAreaTop)))
    }

    /// Top of the content, measured from the top of the window.
    public func contentTop(safeAreaTop: CGFloat) -> CGFloat {
        max(0, safeAreaTop) + contentPadding
    }
}
