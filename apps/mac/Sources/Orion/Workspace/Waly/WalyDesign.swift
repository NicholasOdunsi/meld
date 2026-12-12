import Foundation
import OrionAppCore

@MainActor
enum WalyDesign {
    static func selectedScreen(circles: [WalyCircle], screens: [StreamScreen]) -> StreamScreen? {
        let ids = Set(circles.filter { $0.tool == .canvas }.compactMap(\.screenID))
        guard ids.count == 1, let id = ids.first else { return nil }
        return screens.first { $0.id == id && $0.state == .built }
    }

    /// Words that point at the open doc: "based on these documents", "from the plan".
    private static let docWords = ["document", "documents", "doc", "docs", "plan", "brief", "spec", "notes", "based on"]

    /// The design request, with the open doc as the brief when the request points at it or Docs
    /// is where you were working. Fits the 4,000-character limit; the doc is what gets cut.
    static func brief(_ request: String, docTitle: String?, docText: String?, docsFocused: Bool) -> String {
        let limit = 4_000
        let ask = String(request.prefix(limit))
        let lowered = request.lowercased()
        let pointsAtDoc = docWords.contains { word in
            lowered.range(of: "\\b\(word)\\b", options: .regularExpression) != nil
        }
        guard pointsAtDoc || docsFocused,
              let text = docText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return ask }
        let title = docTitle?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled"
        let header = "\n\nBuild the screens from this document, “\(title)”. Use its steps, names and content:\n"
        let room = limit - ask.count - header.count
        guard room > 200 else { return ask }
        return ask + header + String(text.prefix(room))
    }

    static func generate(_ instruction: String, title: String?, screen: StreamScreen?, roomID: String,
                         frame: FrameModel, model: WorkspaceModel, waly: WalyController, session: Int) async {
        let cancels = waly.cancels
        /// Still wanted: no esc, same project. Summoning Waly for something else doesn't stop it.
        func wanted() -> Bool { !Task.isCancelled && waly.cancels == cancels && frame.visibleStream?.roomID == roomID }
        /// Waly's bubble still belongs to this job.
        func owns() -> Bool { waly.isCurrent(session) }
        func current() -> Bool { wanted() && owns() }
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
        let open = screen == nil ? model.docs.current?.doc : nil
        let request = brief(instruction, docTitle: open?.title, docText: open?.body,
                            docsFocused: model.focused == .docs && model.droppedFile == nil)
        let start = await frame.startWalyDesign(roomID: roomID, instruction: request,
                                               name: screen == nil ? title : nil, screenID: screen?.id)
        guard current() else { return }
        guard case .queued(let taskID) = start else {
            if case .failed(let message) = start { fail(message) }
            else { fail("The design couldn’t be started. Try again.") }
            return
        }

        let deadline = ContinuousClock.now + .seconds(600)
        while wanted(), ContinuousClock.now < deadline {
            let status = await frame.walyDesignStatus(roomID: roomID, taskID: taskID)
            guard wanted() else { return }
            switch status {
            case .ready(let screenID, let promoted):
                guard promoted else {
                    fail("I saved a version, but another update took priority. You can find it in the screen’s version history.")
                    return
                }
                let label = name ?? "your prototype"
                guard owns() else {
                    // You moved on to something else: the screen is on Canvas; don't pull you away.
                    if waly.state == .resting { waly.say(.pill(screen == nil ? "Added \(label) to Canvas" : "Updated \(label) on Canvas")) }
                    return
                }
                model.request(.canvas)
                guard model.panes.tools.contains(.canvas) else {
                    fail("Your design is saved. Close a pane to make room for Canvas.")
                    return
                }
                frame.focusWorkspaceScreen(screenID, roomID: roomID)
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

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
