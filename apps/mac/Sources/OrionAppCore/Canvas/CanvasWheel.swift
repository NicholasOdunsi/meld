import CoreGraphics
import Foundation

/// What the pointer is over when a wheel or pinch arrives.
public enum CanvasPointerUnder: Equatable, Sendable {
    /// Empty canvas, a shape, or chrome that sits on the board.
    case canvas
    /// A screen frame, including one that is asleep.
    case screen
    /// A flow card, folded or open.
    case flowCard
    /// A live web page, whether it is being used or only open for tweaking.
    case livePage
}

/// A trackpad pinch, or a scroll wheel (including two-finger scroll).
public enum CanvasWheelEvent: Equatable, Sendable {
    case magnify
    case scroll
}

/// Where a wheel or pinch goes.
public enum CanvasWheelRoute: Equatable, Sendable {
    /// Zoom the canvas, anchored at the pointer.
    case zoomCanvas
    /// Pan the canvas.
    case panCanvas
    /// Let the live page scroll itself.
    case scrollPage
}

/// Decides who takes a wheel or pinch. A pinch always zooms the canvas, wherever the pointer is.
/// ⌘ or ⌃ with the wheel does too. A plain two-finger scroll scrolls a playing live page, and pans
/// the canvas everywhere else, including over a screen, a flow card, or a page open for tweaking.
public enum CanvasWheel {
    public static func route(
        _ event: CanvasWheelEvent,
        command: Bool,
        control: Bool,
        under: CanvasPointerUnder,
        playing: Bool
    ) -> CanvasWheelRoute {
        switch event {
        case .magnify:
            return .zoomCanvas
        case .scroll:
            if command || control { return .zoomCanvas }
            if under == .livePage && playing { return .scrollPage }
            return .panCanvas
        }
    }
}
