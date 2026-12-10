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
        view.window?.invalidateCursorRects(for: view)
    }
}

final class BoardEventView: NSView {
    var interaction: BoardInteraction?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        interaction?.mouseDown(at: point(event), modifiers: event.modifierFlags, clickCount: event.clickCount)
        refreshCursor()
    }

    override func mouseDragged(with event: NSEvent) {
        interaction?.mouseDragged(to: point(event), modifiers: event.modifierFlags)
    }

    override func mouseUp(with event: NSEvent) {
        interaction?.mouseUp(at: point(event), modifiers: event.modifierFlags)
        refreshCursor()
    }

    override func scrollWheel(with event: NSEvent) {
        interaction?.scroll(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas,
                            modifiers: event.modifierFlags, at: point(event))
    }

    override func magnify(with event: NSEvent) {
        interaction?.magnify(by: event.magnification, at: point(event))
    }

    override func keyDown(with event: NSEvent) {
        if interaction?.keyDown(event) != true { super.keyDown(with: event) }
        refreshCursor()
    }

    override func keyUp(with event: NSEvent) {
        if interaction?.keyUp(event) != true { super.keyUp(with: event) }
        refreshCursor()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: interaction?.cursor ?? .arrow)
        // Added last, so a handle wins over the board cursor underneath it.
        for (rect, handle) in interaction?.handleCursorRects() ?? [] {
            addCursorRect(rect, cursor: BoardInteraction.resizeCursor(handle))
        }
    }

    private func refreshCursor() { window?.invalidateCursorRects(for: self) }
    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
}
