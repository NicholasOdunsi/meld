import AppKit
import OrionAppCore

/// Turns pointer, scroll and key input into board changes. This file handles navigation;
/// BoardInteraction+Select (1.11) and BoardInteraction+Create (1.12) handle the other tools.
@MainActor
final class BoardInteraction {
    enum Drag {
        case none
        case panning(last: CGPoint)
    }

    let store: BoardStore
    var drag: Drag = .none
    var spaceHeld = false

    init(store: BoardStore) { self.store = store }

    var cursor: NSCursor {
        if case .panning = drag { return .closedHand }
        if spaceHeld || store.tool == .hand { return .openHand }
        return store.tool == .select ? .arrow : .crosshair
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

    // Other tools. Tasks 1.11 and 1.12 replace these bodies.
    func toolDown(at point: CGPoint, modifiers: NSEvent.ModifierFlags, clickCount: Int) {}
    func toolDragged(to point: CGPoint, modifiers: NSEvent.ModifierFlags) {}
    func toolUp(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {}
    func toolKeyDown(_ event: NSEvent) -> Bool { false }
}
