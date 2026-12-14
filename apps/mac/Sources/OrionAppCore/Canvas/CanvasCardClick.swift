import Foundation

/// Where a click on a screen or flow card goes.
///
/// A double-click plays, the same as ▶. The tweak panel opens only from Edit.
/// While the page is not being used, a double-click belongs to the canvas, so the web view
/// cannot select a word. A single click stays on the page so Edit can pick an element.
public enum CanvasCardClick {
    public enum Route: Equatable, Sendable {
        case play
        case tweak
    }

    /// `editButton` wins, so a click on Edit never plays. A double-click anywhere else plays.
    public static func route(doubleClick: Bool, editButton: Bool) -> Route? {
        if editButton { return .tweak }
        if doubleClick { return .play }
        return nil
    }

    /// Whether the live page should take this click. `mouseDownClickCount` is nil for moves and
    /// for anything that isn't a mouse-down, which the page keeps so hover and picking still work.
    public static func pageReceives(playing: Bool, mouseDownClickCount: Int?) -> Bool {
        guard let mouseDownClickCount else { return true }
        if playing { return true }
        return mouseDownClickCount < 2
    }
}
