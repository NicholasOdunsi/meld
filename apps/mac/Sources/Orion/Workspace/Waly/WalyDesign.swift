import Foundation
import OrionAppCore

@MainActor
enum WalyDesign {
    static func selectedScreen(circles: [WalyCircle], screens: [StreamScreen]) -> StreamScreen? {
        let ids = Set(circles.filter { $0.tool == .canvas }.compactMap(\.screenID))
        guard ids.count == 1, let id = ids.first else { return nil }
        return screens.first { $0.id == id && $0.state == .built }
    }

    static func generate(_ instruction: String, title: String?, screen: StreamScreen?, roomID: String,
                         frame: FrameModel, model: WorkspaceModel, waly: WalyController, session: Int) async {
        func current() -> Bool {
            !Task.isCancelled && waly.isCurrent(session) && frame.visibleStream?.roomID == roomID
        }
        func fail(_ text: String) {
            guard current() else { return }
            waly.say(.init(text: text, style: .bubble))
            waly.apply(.needsYou)
        }

        guard current() else { return }
        model.dismissWalyActions()
        guard model.panes.tools.contains(.canvas) || model.panes.tools.count < PaneLayout.maxPanes else {
            fail("Close a pane to make room for Canvas.")
            return
        }
        if let screen, screen.updating {
            fail("That screen is already updating. Try again when it finishes.")
            return
        }
        waly.apply(.working)
        let name = screen?.name ?? title
        let action = name.map { screen == nil ? "Designing \($0)…" : "Updating \($0)…" } ?? "Designing your prototype…"
        let started = ContinuousClock.now
        func progress() -> String { WalyProgress.text(action, elapsed: .now - started, typical: "3–6 minutes") }
        waly.say(.init(text: progress(), style: .bubble))
        let start = await frame.startWalyDesign(roomID: roomID, instruction: String(instruction.prefix(4_000)),
                                               name: screen == nil ? title : nil, screenID: screen?.id)
        guard current() else { return }
        guard case .queued(let taskID) = start else {
            if case .failed(let message) = start { fail(message) }
            else { fail("The design couldn’t be started. Try again.") }
            return
        }

        let deadline = ContinuousClock.now + .seconds(600)
        while current(), ContinuousClock.now < deadline {
            let status = await frame.walyDesignStatus(roomID: roomID, taskID: taskID)
            guard current() else { return }
            switch status {
            case .ready(let screenID, let promoted):
                guard promoted else {
                    fail("I saved a version, but another update took priority. You can find it in the screen’s version history.")
                    return
                }
                model.request(.canvas)
                guard model.panes.tools.contains(.canvas) else {
                    fail("Your design is saved. Close a pane to make room for Canvas.")
                    return
                }
                frame.focusWorkspaceScreen(screenID, roomID: roomID)
                let label = name ?? "your prototype"
                waly.say(.pill(screen == nil ? "Added \(label) to Canvas" : "Updated \(label) on Canvas"))
                waly.apply(.done)
                return
            case .failed(let message):
                fail(message)
                return
            case .queued, .pending:
                try? await Task.sleep(for: .seconds(2))
                if current() { waly.updateProgress(progress()) }
            }
        }
        fail("The design is taking longer than expected. Check Canvas for the result.")
    }
}
