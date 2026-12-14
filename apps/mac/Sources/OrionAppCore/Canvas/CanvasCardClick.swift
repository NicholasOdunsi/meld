import Foundation

/// Where a click on a live screen goes. A double-click plays, the same as ▶; the tweak panel
/// opens only from Edit. While the page is not being used, a double-click belongs to the canvas,
/// so the web view cannot select a word. A single click stays on the page so Edit can pick an element.
public enum CanvasCardClick {
    /// Whether the live page should take this click. `mouseDownClickCount` is nil for moves and
    /// for anything that isn't a mouse-down, which the page keeps so hover and picking still work.
    public static func pageReceives(playing: Bool, mouseDownClickCount: Int?) -> Bool {
        guard let mouseDownClickCount else { return true }
        if playing { return true }
        return mouseDownClickCount < 2
    }
}
