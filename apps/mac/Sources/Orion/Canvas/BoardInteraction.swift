import AppKit
import OrionAppCore

/// Turns pointer, scroll and key input into board changes. This file handles navigation;
/// BoardInteraction+Select (1.11) and BoardInteraction+Create (1.12) handle the other tools.
@MainActor
final class BoardInteraction {
    enum Drag {
        case none
        case panning(last: CGPoint)
        case moving(last: CGPoint)
        case resizing(id: String, handle: BoardHandle, original: CGRect)
        case marquee(start: CGPoint, additive: Set<String>)
        case creating(id: String, start: CGPoint, tool: BoardTool)
        case drawing(id: String, points: [CGPoint])
        case erasing(erased: Set<String>)
    }

    let store: BoardStore
    var drag: Drag = .none
    var spaceHeld = false
    /// Double-click on a screen frame. The canvas wakes that screen.
    var onOpenScreen: (@MainActor (String) -> Void)?

    init(store: BoardStore) { self.store = store }

    var cursor: NSCursor {
        if case .panning = drag { return .closedHand }
        if case .resizing(_, let handle, _) = drag { return Self.resizeCursor(handle) }
        if spaceHeld || store.tool == .hand { return .openHand }
        return store.tool == .select ? .arrow : .crosshair
    }

    /// Resize cursors for the handles of the single selected shape, in view points.
    /// Empty while panning or using another tool, so the board cursor stays as it is.
    func handleCursorRects() -> [(CGRect, BoardHandle)] {
        guard store.tool == .select, !spaceHeld, store.selection.count == 1,
              let id = store.selection.first,
              let element = store.document.element(id: id), element.angle == 0, !element.isLocked
        else { return [] }
        let box = store.camera.toView(BoardGeometry.box(of: element)).insetBy(dx: -4, dy: -4)
        return BoardHandle.allCases.map { handle in
            let point = BoardHandles.position(handle, of: box)
            return (CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12), handle)
        }
    }

    static func resizeCursor(_ handle: BoardHandle) -> NSCursor {
        if #available(macOS 15, *) {
            let position: NSCursor.FrameResizePosition = switch handle {
            case .top: .top
            case .bottom: .bottom
            case .left: .left
            case .right: .right
            case .topLeft: .topLeft
            case .topRight: .topRight
            case .bottomLeft: .bottomLeft
            case .bottomRight: .bottomRight
            }
            return NSCursor.frameResize(position: position, directions: .all)
        }
        switch handle.resizeAxis {
        case .horizontal: return .resizeLeftRight
        case .vertical: return .resizeUpDown
        case .diagonalDown, .diagonalUp: return .crosshair
        }
    }

    func mouseDown(at point: CGPoint, modifiers: NSEvent.ModifierFlags, clickCount: Int) {
        if store.tool == .hand || spaceHeld {
            drag = .panning(last: point)
            return
        }
        toolDown(at: point, modifiers: modifiers, clickCount: clickCount)
    }

    func mouseDragged(to point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        if case .panning(let last) = drag {
            store.camera.pan(by: CGSize(width: point.x - last.x, height: point.y - last.y))
            drag = .panning(last: point)
            return
        }
        toolDragged(to: point, modifiers: modifiers)
    }

    func mouseUp(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        if case .panning = drag {
            drag = .none
            return
        }
        toolUp(at: point, modifiers: modifiers)
    }

    /// Two-finger scroll pans. ⌘ or ⌃ with the wheel zooms around the pointer. A plain mouse
    /// wheel pans vertically (⇧ for horizontal).
    func scroll(dx: CGFloat, dy: CGFloat, precise: Bool, modifiers: NSEvent.ModifierFlags, at point: CGPoint) {
        if modifiers.contains(.command) || modifiers.contains(.control) {
            let factor = exp(Double(dy) * (precise ? 0.01 : 0.1))
            store.camera.setZoom(store.camera.zoom * factor, keeping: point)
            return
        }
        let scale: CGFloat = precise ? 1 : 10
        if !precise && modifiers.contains(.shift) {
            store.camera.pan(by: CGSize(width: dy * scale, height: 0))
        } else {
            store.camera.pan(by: CGSize(width: dx * scale, height: dy * scale))
        }
    }

    func magnify(by amount: CGFloat, at point: CGPoint) {
        store.camera.setZoom(store.camera.zoom * (1 + Double(amount)), keeping: point)
    }

    func keyDown(_ event: NSEvent) -> Bool {
        if event.keyCode == 49, store.editingTextID == nil {
            spaceHeld = true
            return true
        }
        return toolKeyDown(event)
    }

    func keyUp(_ event: NSEvent) -> Bool {
        guard event.keyCode == 49 else { return false }
        spaceHeld = false
        return true
    }

    func toolDown(at point: CGPoint, modifiers: NSEvent.ModifierFlags, clickCount: Int) {
        switch store.tool {
        case .select: selectDown(at: point, modifiers: modifiers, clickCount: clickCount)
        case .hand, .image: break
        default: createDown(at: point, modifiers: modifiers)
        }
    }
    func toolDragged(to point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        switch store.tool {
        case .select: selectDragged(to: point, modifiers: modifiers)
        case .hand, .image: break
        default: createDragged(to: point, modifiers: modifiers)
        }
    }
    func toolUp(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        switch store.tool {
        case .select: selectUp(at: point, modifiers: modifiers)
        case .hand, .image: break
        default: createUp(at: point, modifiers: modifiers)
        }
    }
    func toolKeyDown(_ event: NSEvent) -> Bool { handleKey(event) }
}
