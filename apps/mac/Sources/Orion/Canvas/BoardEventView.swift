import AppKit
import SwiftUI

/// Catches pointer, scroll, pinch and key input over the board and hands it to BoardInteraction.
struct BoardEventCatcher: NSViewRepresentable {
    let interaction: BoardInteraction

    func makeNSView(context: Context) -> BoardEventView {
        let view = BoardEventView()
        view.interaction = interaction
        return view
    }

    func updateNSView(_ view: BoardEventView, context: Context) {
        view.interaction = interaction
        // The tool, selection or camera behind this update may have moved a handle under the pointer.
        view.refreshCursor()
    }
}

final class BoardEventView: NSView {
    var interaction: BoardInteraction?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInActiveApp, .inVisibleRect],
            owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { applyCursor(at: point(event)) }
    override func mouseMoved(with event: NSEvent) { applyCursor(at: point(event)) }
    override func cursorUpdate(with event: NSEvent) { applyCursor(at: point(event)) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        interaction?.mouseDown(at: point(event), modifiers: event.modifierFlags, clickCount: event.clickCount)
        applyCursor(at: point(event))
    }

    override func mouseDragged(with event: NSEvent) {
        interaction?.mouseDragged(to: point(event), modifiers: event.modifierFlags)
        applyCursor(at: point(event))
    }

    override func mouseUp(with event: NSEvent) {
        interaction?.mouseUp(at: point(event), modifiers: event.modifierFlags)
        applyCursor(at: point(event))
    }

    override func scrollWheel(with event: NSEvent) {
        interaction?.scroll(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas,
                            modifiers: event.modifierFlags, at: point(event))
        applyCursor(at: point(event))
    }

    override func magnify(with event: NSEvent) {
        interaction?.magnify(by: event.magnification, at: point(event))
        applyCursor(at: point(event))
    }

    override func keyDown(with event: NSEvent) {
        if interaction?.keyDown(event) != true { super.keyDown(with: event) }
        refreshCursor()
    }

    override func keyUp(with event: NSEvent) {
        if interaction?.keyUp(event) != true { super.keyUp(with: event) }
        refreshCursor()
    }

    /// A Space that goes down while the board has focus and comes up after it lost focus
    /// would leave the hand stuck, so losing focus counts as letting go.
    override func resignFirstResponder() -> Bool {
        interaction?.spaceHeld = false
        return super.resignFirstResponder()
    }

    /// Sets the cursor for wherever the pointer is now, without waiting for it to move. Used after
    /// anything that can change the answer while the pointer stands still: Space, tool, selection, camera.
    func refreshCursor() {
        guard let window else { return }
        applyCursor(at: pointer?() ?? convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    /// Where the pointer is, in view points. Tests set this; the app reads it from the window.
    var pointer: (() -> CGPoint)?

    /// What this view does to the cursor, given the pointer at `point` (view points).
    /// While a drag is in progress it always wins, so the drag cursor holds even when the pointer
    /// leaves the handle or the board. Otherwise the board only sets it where the board is what
    /// the pointer is over. A web page, a text field or the chrome set their own.
    private func applyCursor(at point: CGPoint) {
        guard let interaction else { return }
        let dragging = interaction.cursorDrag != .none
        if !dragging {
            guard bounds.contains(point) else { return }
            switch whatIsUnder(point) {
            case .board: break
            case .page, .field: return
            case .chrome:
                // Chrome has no cursor of its own, so take back the board's leftover.
                if let applied, NSCursor.current == applied {
                    NSCursor.arrow.set()
                    self.applied = nil
                }
                return
            }
        }
        let cursor = interaction.cursor(at: point)
        cursor.set()
        applied = cursor
    }

    private enum Under { case board, page, field, chrome }

    private func whatIsUnder(_ point: CGPoint) -> Under {
        guard let window, let frame = window.contentView?.superview,
              let hit = frame.hitTest(convert(point, to: nil)) else { return .chrome }
        if hit === self { return .board }
        var view: NSView? = hit
        while let current = view {
            if current is LiveScreenContainer { return .page }
            if current is NSText || current is NSTextField { return .field }
            view = current.superview
        }
        return .chrome
    }

    private var applied: NSCursor?
    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
}
