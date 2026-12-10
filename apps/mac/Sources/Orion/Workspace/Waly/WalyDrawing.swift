import Foundation
import OrionAppCore

@MainActor
enum WalyDrawing {
    /// `native` is the Settings switch, read once when the drawing starts.
    static func draw(_ instruction: String, roomID: String, frame: FrameModel, model: WorkspaceModel,
                     waly: WalyController, session: Int, native: Bool = NativeCanvas.isOn) async {
        func current() -> Bool {
            !Task.isCancelled && waly.isCurrent(session) && frame.workspaceCanvasRoomID == roomID
        }
        func fail(_ message: String) {
            guard current() else { return }
            waly.say(.init(text: message, style: .bubble))
            waly.apply(.needsYou)
        }

        guard current() else { return }
        model.dismissWalyActions()
        guard model.panes.tools.contains(.canvas) || model.panes.tools.count < PaneLayout.maxPanes else {
            fail("Close a pane to make room for Canvas.")
            return
        }

        waly.apply(.working)
        waly.say(.init(text: "Drawing on Canvas…", style: .bubble))
        let started = await frame.startWalyDrawing(roomID: roomID, instruction: instruction)
        guard current() else { return }
        guard case .queued(let taskID) = started else {
            if case .failed(let message) = started { fail(message) }
            else { fail("I couldn’t start the drawing. Try again.") }
            return
        }
        model.request(.canvas)
        let deadline = ContinuousClock.now + .seconds(150)
        var placedOnBoard = false
        poll: while current(), ContinuousClock.now < deadline, model.panes.tools.contains(.canvas) {
            if native {
                let fetched = await frame.walyDrawingResult(roomID: roomID, taskID: taskID)
                guard current() else { return }
                switch fetched {
                case .ready(let drawing):
                    if place(drawing, taskID: taskID, on: frame.boardStore(for: roomID)) {
                        placedOnBoard = true
                        break poll
                    }
                    try? await Task.sleep(for: .seconds(1.5))
                case .pending:
                    try? await Task.sleep(for: .seconds(1.5))
                case .failed:
                    // The web path shows the same words when the drawing task failed.
                    fail("Waly couldn’t finish the drawing. Try again.")
                    return
                }
            } else {
                let status = await frame.applyWalyDrawing(roomID: roomID, taskID: taskID)
                guard current() else { return }
                switch status {
                case .saved:
                    placedOnBoard = true
                    break poll
                case .failed(let message):
                    fail(message)
                    return
                case .queued, .pending, .unavailable:
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        }
        if placedOnBoard {
            waly.say(.pill("Added your drawing to Canvas"))
            waly.apply(.done)
            return
        }
        if !model.panes.tools.contains(.canvas) {
            fail("Canvas was closed before I finished drawing.")
        } else {
            fail("I couldn’t confirm that Canvas saved your drawing. Check Canvas before trying again.")
        }
    }

    /// Adds a ready drawing once, near the centre of the current view, and fits the camera to the new elements.
    /// False while the board is still loading or the view has no size, so the caller keeps polling.
    /// A task whose title is already on the board adds nothing.
    @discardableResult
    static func place(_ drawing: WalyDrawingSpec, taskID: String, on store: BoardStore) -> Bool {
        guard store.canEdit else { return false }
        if store.elements.contains(where: { $0.id == WalyDrawingLayout.anchorID(taskID: taskID) }) {
            return true
        }
        guard store.viewSize.width > 0, store.viewSize.height > 0 else { return false }
        let centre = store.camera.toScene(CGPoint(x: store.viewSize.width / 2, y: store.viewSize.height / 2))
        let added = WalyDrawingLayout.additions(
            taskID: taskID, drawing: drawing, near: centre, existing: store.elements, ids: store.ids)
        guard !added.isEmpty else { return true }
        store.edit { $0.append(contentsOf: added) }
        if let bounds = BoardGeometry.bounds(of: added) {
            store.camera = BoardCamera.fitting(bounds, in: store.viewSize, maxZoom: 1)
            // The view's first fit would otherwise replace this camera with a fit of the whole board.
            store.didFit()
        }
        return true
    }
}
