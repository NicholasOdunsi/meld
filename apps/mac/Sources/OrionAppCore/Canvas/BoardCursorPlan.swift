import CoreGraphics

/// Which pointer the board should show. The Mac app maps each kind to an NSCursor.
public enum BoardCursorKind: Equatable, Sendable {
    case arrow, crosshair, iBeam, openHand, closedHand
    case resize(BoardHandle)
}

/// What the pointer is doing right now, reduced to what decides the cursor.
public enum BoardCursorDrag: Equatable, Sendable {
    case none
    case panning
    case moving
    case resizing(BoardHandle)
    /// A marquee, a shape being drawn, a pen stroke or an eraser sweep. The tool's own cursor stays.
    case other
}

public enum BoardCursorPlan {
    /// The cursor for the current state. `handle` is the resize handle under the pointer, if any;
    /// the caller only needs to look it up when the pointer is over the board.
    public static func kind(tool: BoardTool, spaceHeld: Bool, drag: BoardCursorDrag, handle: BoardHandle?) -> BoardCursorKind {
        switch drag {
        case .panning, .moving: return .closedHand
        case .resizing(let grabbed): return .resize(grabbed)
        case .none, .other: break
        }
        if drag == .none, spaceHeld || tool == .hand { return .openHand }
        if drag == .none, tool == .select, let handle { return .resize(handle) }
        return toolKind(tool)
    }

    private static func toolKind(_ tool: BoardTool) -> BoardCursorKind {
        switch tool {
        case .select: .arrow
        case .hand: .openHand
        case .text: .iBeam
        case .frame, .pen, .rectangle, .ellipse, .triangle, .diamond, .line, .arrow, .image, .eraser: .crosshair
        }
    }
}
