import Foundation
import OrionAppCore

@MainActor
enum WalyDrawing {
    static func draw(_ instruction: String, roomID: String, frame: FrameModel, model: WorkspaceModel,
                     waly: WalyController, session: Int) async {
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
        while current(), ContinuousClock.now < deadline, model.panes.tools.contains(.canvas) {
            let status = await frame.applyWalyDrawing(roomID: roomID, taskID: taskID)
            guard current() else { return }
            switch status {
            case .saved:
                waly.say(.pill("Added your drawing to Canvas"))
                waly.apply(.done)
                return
            case .failed(let message):
                fail(message)
                return
            case .queued, .pending, .unavailable:
                try? await Task.sleep(for: .seconds(2))
            }
        }
        if !model.panes.tools.contains(.canvas) {
            fail("Canvas was closed before I finished drawing.")
        } else {
            fail("I couldn’t confirm that Canvas saved your drawing. Check Canvas before trying again.")
        }
    }
}
