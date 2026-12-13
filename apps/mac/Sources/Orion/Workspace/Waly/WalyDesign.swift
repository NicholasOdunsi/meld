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

    /// A flow plan reads this much of the open doc; a screen brief keeps 4,000 characters.
    static let planDocLimit = 12_000

    private static func pointsAtDoc(_ request: String) -> Bool {
        let lowered = request.lowercased()
        return docWords.contains { word in
            lowered.range(of: "\\b\(word)\\b", options: .regularExpression) != nil
        }
    }

    /// The design request, with the open doc as the brief when the request points at it or Docs
    /// is where you were working. Fits the 4,000-character limit; the doc is what gets cut.
    static func brief(_ request: String, docTitle: String?, docText: String?, docsFocused: Bool) -> String {
        let limit = 4_000
        let ask = String(request.prefix(limit))
        guard pointsAtDoc(request) || docsFocused,
              let text = docText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return ask }
        let title = docTitle?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled"
        let header = "\n\nBuild the screens from this document, “\(title)”. Use its steps, names and content:\n"
        let room = limit - ask.count - header.count
        guard room > 200 else { return ask }
        return ask + header + String(text.prefix(room))
    }

    struct PlanDoc: Equatable {
        let title: String
        let text: String
    }

    /// The open doc for a flow plan, by the same rule as `brief`, with room for 12,000 characters:
    /// the plan is where the doc matters most.
    static func planDoc(_ request: String, docTitle: String?, docText: String?, docsFocused: Bool) -> PlanDoc? {
        guard pointsAtDoc(request) || docsFocused,
              let text = docText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        let title = docTitle?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled"
        return PlanDoc(title: String(title.prefix(200)), text: String(text.prefix(planDocLimit)))
    }

    static func planningText(_ title: String?) -> String {
        "Planning \(title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "your flow")…"
    }

    static func designingText(ready: Int, total: Int) -> String {
        "Designing \(total) \(total == 1 ? "screen" : "screens")… (\(ready) of \(total) ready)"
    }

    static func addedText(name: String, built: Int, total: Int) -> String {
        built < total ? "Added \(name) to Canvas (\(built) of \(total) built)" : "Added \(name) to Canvas"
    }

    /// Something new becomes a planned flow; a circled screen is updated in place.
    static func generate(_ instruction: String, title: String?, screen: StreamScreen?, roomID: String,
                         frame: FrameModel, model: WorkspaceModel, waly: WalyController, session: Int,
                         poll: Duration = .seconds(2)) async {
        guard let screen else {
            await designFlow(instruction, title: title, roomID: roomID, frame: frame, model: model,
                             waly: waly, session: session, poll: poll)
            return
        }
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
        if screen.updating {
            fail("That screen is already updating. Try again when it finishes.")
            return
        }
        waly.apply(.working)
        let action = "Updating \(screen.name)…"
        let started = ContinuousClock.now
        func progress() -> String { WalyProgress.text(action, elapsed: .now - started, typical: "3–6 minutes") }
        waly.say(.init(text: progress(), style: .bubble))
        let start = await frame.startWalyDesign(roomID: roomID, instruction: String(instruction.prefix(4_000)),
                                               name: nil, screenID: screen.id)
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
                guard owns() else {
                    // You moved on to something else: the screen is on Canvas; don't pull you away.
                    if waly.state == .resting { waly.say(.pill("Updated \(screen.name) on Canvas")) }
                    return
                }
                model.request(.canvas)
                guard model.panes.tools.contains(.canvas) else {
                    fail("Your design is saved. Close a pane to make room for Canvas.")
                    return
                }
                frame.focusWorkspaceScreen(screenID, roomID: roomID)
                waly.say(.pill("Updated \(screen.name) on Canvas"))
                waly.apply(.done)
                return
            case .failed(let message):
                fail(message)
                return
            case .queued, .pending:
                try? await Task.sleep(for: poll)
                if current() { waly.updateProgress(progress()) }
            }
        }
        fail("The design is taking longer than expected. Check Canvas for the result.")
    }

    /// Plan the flow (reading the open doc), then build it: "Planning <name>…" →
    /// "Designing N screens… (k of N ready)" → "Added <name> to Canvas", then focus the flow card.
    static func designFlow(_ instruction: String, title: String?, roomID: String, frame: FrameModel,
                           model: WorkspaceModel, waly: WalyController, session: Int, poll: Duration) async {
        let cancels = waly.cancels
        func wanted() -> Bool { !Task.isCancelled && waly.cancels == cancels && frame.visibleStream?.roomID == roomID }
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
        waly.apply(.working)
        var action = planningText(title)
        var typical = "1–2 minutes"
        let started = ContinuousClock.now
        func progress() -> String { WalyProgress.text(action, elapsed: .now - started, typical: typical) }
        waly.say(.init(text: progress(), style: .bubble))
        let open = model.docs.current?.doc
        let doc = planDoc(instruction, docTitle: open?.title, docText: open?.body,
                          docsFocused: model.focused == .docs && model.droppedFile == nil)
        let start = await frame.startWalyDesignFlow(roomID: roomID, instruction: String(instruction.prefix(4_000)),
                                                    docTitle: doc?.title, docText: doc?.text)
        guard current() else { return }
        guard case .queued(let flowID, _) = start else {
            if case .failed(let message) = start { fail(message) }
            else { fail("The flow couldn’t be started. Try again.") }
            return
        }

        // Planning, then one or two build batches of up to 12 minutes each.
        let deadline = ContinuousClock.now + .seconds(1_200)
        while wanted(), ContinuousClock.now < deadline {
            let status = await frame.walyDesignFlowStatus(roomID: roomID, flowID: flowID)
            guard wanted() else { return }
            switch status {
            case .ready(_, let name, let screenIDs, let total):
                let label = name.isEmpty ? (title?.nilIfEmpty ?? "your flow") : name
                let pill = addedText(name: label, built: screenIDs.count, total: total)
                guard owns() else {
                    // You moved on to something else: the flow is on Canvas; don't pull you away.
                    if waly.state == .resting { waly.say(.pill(pill)) }
                    return
                }
                model.request(.canvas)
                guard model.panes.tools.contains(.canvas) else {
                    fail("Your flow is saved. Close a pane to make room for Canvas.")
                    return
                }
                // Part 1 fits the flow's card when the screen belongs to a flow.
                if let first = screenIDs.first { frame.focusWorkspaceScreen(first, roomID: roomID) }
                waly.say(.pill(pill))
                waly.apply(.done)
                return
            case .failed(let message):
                fail(message)
                return
            case .building(_, let ready, let total):
                action = designingText(ready: ready, total: total)
                typical = "3–6 minutes"
            case .queued, .planning:
                break
            }
            if current() { waly.updateProgress(progress()) }
            try? await Task.sleep(for: poll)
        }
        fail("The flow is taking longer than expected. Check Canvas for the result.")
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
