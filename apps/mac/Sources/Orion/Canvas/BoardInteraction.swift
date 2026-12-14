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
    /// Double-click on a screen frame. The canvas uses that screen, the same as ▶.
    var onOpenScreen: (@MainActor (String) -> Void)?
    /// Edit on a screen or flow card. The canvas opens tweak mode and element picking.
    var onEditScreen: (@MainActor (String) -> Void)?
    /// Esc. Stops playing and leaves edit.
    var onEscape: (@MainActor () -> Void)?
    /// What a view point is over, and whether that live page is being used. The wheel asks this
    /// before it zooms, pans, or lets the page scroll.
    var pointerSurface: (@MainActor (CGPoint) -> (under: CanvasPointerUnder, playing: Bool))?

    init(store: BoardStore) { self.store = store }

    /// What the drag in progress means for the pointer.
    var cursorDrag: BoardCursorDrag {
        switch drag {
        case .none: .none
        case .panning: .panning
        case .moving: .moving
        case .resizing(_, let handle, _): .resizing(handle)
        case .marquee, .creating, .drawing, .erasing: .other
        }
    }

    /// The cursor for the current state. `point` is the pointer in view points, or nil when it
    /// is not over the board (so no handle can be under it).
    func cursorKind(at point: CGPoint?) -> BoardCursorKind {
        let handle = point.flatMap { handleUnder($0)?.1 }
        return BoardCursorPlan.kind(tool: store.tool, spaceHeld: spaceHeld, drag: cursorDrag, handle: handle)
    }

    func cursor(at point: CGPoint?) -> NSCursor { Self.nsCursor(cursorKind(at: point)) }

    static func nsCursor(_ kind: BoardCursorKind) -> NSCursor {
        switch kind {
        case .arrow: .arrow
        case .crosshair: .crosshair
        case .iBeam: .iBeam
        case .openHand: .openHand
        case .closedHand: .closedHand
        case .resize(let handle): resizeCursor(handle)
        }
    }

    /// The squares around the selected shape's resize handles, in view points. A live screen
    /// lets clicks and the pointer through here, so the handles still win over the page.
    /// Empty unless the Select tool is active.
    func handleZones() -> [CGRect] {
        guard store.tool == .select, !spaceHeld, let (_, _, viewBox) = selectedHandleBox() else { return [] }
        return BoardHandle.allCases.map { handle in
            let point = BoardHandles.position(handle, of: viewBox)
            return CGRect(x: point.x - Self.handleRadius, y: point.y - Self.handleRadius,
                          width: Self.handleRadius * 2, height: Self.handleRadius * 2)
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

    /// The screen or flow card under the pointer, so its header can show controls only while hovered.
    /// The header sits just above the card, so a point there still counts. Nil clears it.
    func noteHover(at point: CGPoint?) {
        let next = hoveredEmbeddable(at: point)
        if store.hoveredElementID != next { store.hoveredElementID = next }
    }

    private func hoveredEmbeddable(at point: CGPoint?) -> String? {
        guard let point else { return nil }
        let scene = store.camera.toScene(point)
        if let hit = BoardGeometry.topmostHit(scene, in: store.elements, tolerance: 0),
           store.document.element(id: hit)?.kind == .embeddable {
            return hit
        }
        let lift = ScreenPlayPlacement.side + ScreenPlayPlacement.gap
        for element in store.elements.reversed() where !element.isDeleted && element.kind == .embeddable {
            let box = store.camera.toView(BoardGeometry.box(of: element))
            let bar = CGRect(x: box.minX, y: box.minY - lift, width: box.width, height: lift)
            if bar.contains(point) { return element.id }
        }
        return nil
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

    /// Sends a wheel or pinch to the canvas, anchored at `point` (view points). Returns true when the
    /// canvas took it. A plain scroll over a playing live page returns false so the page can scroll.
    @discardableResult
    func takeWheel(_ event: NSEvent, at point: CGPoint) -> Bool {
        let kind: CanvasWheelEvent = event.type == .magnify ? .magnify : .scroll
        let sample = pointerSurface?(point) ?? (under: .canvas, playing: false)
        let route = CanvasWheel.route(
            kind, command: event.modifierFlags.contains(.command), control: event.modifierFlags.contains(.control),
            under: sample.under, playing: sample.playing)
        switch route {
        case .zoomCanvas:
            if kind == .magnify {
                magnify(by: event.magnification, at: point)
            } else {
                scroll(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas,
                       modifiers: event.modifierFlags, at: point)
            }
            return true
        case .panCanvas:
            scroll(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas,
                   modifiers: event.modifierFlags, at: point)
            return true
        case .scrollPage:
            return false
        }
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
