import Foundation
import OrionAppCore

/// Runs a request as a short plan of the tools Waly already has. A failed first plan
/// returns false so the older chooser can take the request.
@MainActor
enum WalyAgent {
    static func run(request: String, session: Int, roomID: String, projectID: String,
                    frame: FrameModel, model: WorkspaceModel, waly: WalyController,
                    circles: [WalyCircle], pointedAt: WalyCircle?, marks: [WalyElementEditor.Mark],
                    memory: WalyRecentMemory = .shared, history: [WalyStepRecord] = [],
                    budget: WalyAgentBudget = .init()) async -> Bool {
        let cancels = waly.cancels
        func stillWanted() -> Bool {
            !Task.isCancelled && waly.cancels == cancels && waly.isCurrent(session)
                && frame.visibleStream?.roomID == roomID && frame.currentProject?.id == projectID
        }
        let stop = await WalyAgentLoop.run(
            request: request,
            snapshot: { snapshot(roomID: roomID, projectID: projectID, frame: frame, model: model,
                                 circles: circles, pointedAt: pointedAt, memory: memory) },
            plan: { request, snapshot, history in
                guard stillWanted() else { return nil }
                let historyJSON = json(history)
                let planned = await frame.routeWalyStep(request: request, snapshot: snapshot,
                                                        historyJSON: historyJSON, roomID: roomID)
                if let planned {
                    let tools = planned.steps.map(\.tool).joined(separator: ", ")
                    WalyDebugLog.write("agent say=\(planned.say ?? "") steps=\(tools) done=\(planned.done)")
                }
                return planned
            },
            perform: { step in
                await perform(step, request: request, session: session, roomID: roomID, projectID: projectID,
                              frame: frame, model: model, waly: waly, marks: marks, stillWanted: stillWanted)
            },
            say: { text in
                guard stillWanted() else { return }
                waly.say(.init(text: text, style: .bubble))
            },
            stillWanted: stillWanted,
            history: history,
            budget: budget
        )
        switch stop.kind {
        case .taskFailed:
            return false
        case .cancelled:
            remember(stop.history, request: request, projectID: projectID, memory: memory)
            return true
        case .finished:
            remember(stop.history, request: request, projectID: projectID, memory: memory)
            if stillWanted(), stop.history.last?.ok == true {
                let waitingOnOwner = model.developmentSetup == .siteNotRunning || model.walyDocUndo != nil
                if !waitingOnOwner, waly.state == .thinking || waly.state == .working || waly.state == .needsYou {
                    waly.apply(.done)
                }
            }
            return true
        case .waiting(let question, let answers):
            guard stillWanted() else { return true }
            remember(stop.history, request: request, projectID: projectID, memory: memory)
            let primary = answers.first ?? "OK"
            let secondary = answers.dropFirst().first ?? "Something else"
            var message = question
            if answers.count > 2 {
                message += "\n\nYou can also say: \(answers[2])"
            }
            model.walyQuestion = .init(
                message: message, button: primary, decline: secondary,
                accept: { next in
                    await resume(answer: primary, request: request, session: next, roomID: roomID,
                                 projectID: projectID, frame: frame, model: model, waly: waly,
                                 circles: circles, pointedAt: pointedAt, marks: marks, memory: memory,
                                 history: stop.history, budget: stop.budget)
                },
                answer: { next in
                    await resume(answer: secondary, request: request, session: next, roomID: roomID,
                                 projectID: projectID, frame: frame, model: model, waly: waly,
                                 circles: circles, pointedAt: pointedAt, marks: marks, memory: memory,
                                 history: stop.history, budget: stop.budget)
                }
            )
            waly.apply(.needsYou)
            return true
        }
    }

    private static func resume(answer: String, request: String, session: Int, roomID: String, projectID: String,
                               frame: FrameModel, model: WorkspaceModel, waly: WalyController,
                               circles: [WalyCircle], pointedAt: WalyCircle?, marks: [WalyElementEditor.Mark],
                               memory: WalyRecentMemory, history: [WalyStepRecord], budget: WalyAgentBudget) async {
        var history = history
        history.append(WalyStepRecord(tool: "ask", ok: true, detail: "Owner answered: \(answer)"))
        _ = await run(request: request, session: session, roomID: roomID, projectID: projectID,
                      frame: frame, model: model, waly: waly, circles: circles, pointedAt: pointedAt,
                      marks: marks, memory: memory, history: history, budget: budget)
    }

    private static func remember(_ history: [WalyStepRecord], request: String, projectID: String, memory: WalyRecentMemory) {
        guard !history.isEmpty else { return }
        let did = history.map { $0.ok ? $0.tool : "\($0.tool) failed" }.joined(separator: ", ")
        memory.record(projectID: projectID, request: request, did: did)
    }

    private static func snapshot(roomID: String, projectID: String, frame: FrameModel, model: WorkspaceModel,
                                 circles: [WalyCircle], pointedAt: WalyCircle?, memory: WalyRecentMemory) -> String {
        let stream = frame.visibleStream
        let openID = model.docs.current?.id
        let docs = model.docs.documents.entries.compactMap { entry -> WalySnapshotDoc? in
            let blank = entry.doc.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && (entry.title.isEmpty || entry.title == "Untitled")
            if blank, entry.id != openID { return nil }
            return WalySnapshotDoc(id: entry.id.uuidString.lowercased(), title: entry.title,
                                   text: entry.doc.body, isOpen: entry.id == openID)
        }
        let screens = (stream?.screens ?? []).map { screen in
            let flow = stream?.flows.first { flow in
                guard let key = screen.screenKey else { return false }
                return flow.plan.screens.contains { $0.key == key }
            }?.name
            return WalySnapshotScreen(key: screen.screenKey ?? screen.id, name: screen.name,
                                      formFactor: screen.formFactor, flow: flow)
        }
        let flows = (stream?.flows ?? []).map { flow in
            let name = flow.kind == .site ? "Site \(flow.name)" : flow.name
            return WalySnapshotFlow(name: name, screens: flow.plan.screens.map(\.name))
        }
        let running = stream?.stars.contains { frame.buildPreview.runningURL(for: $0.id) != nil } == true
            || model.activeDevelopmentPreview(roomID: roomID) != nil
        let circled = circles.map { circle in
            circle.detail.map { "\(circle.tool.title) \($0)" } ?? circle.tool.title
        }
        let pointed = pointedAt.map { item in
            item.detail.map { "\(item.tool.title) \($0)" } ?? item.tool.title
        }
        let panes = model.panes.tools.map { tool in
            let detail = tool == .docs ? (model.droppedFile?.lastPathComponent ?? model.docs.current?.title) : nil
            return WalySnapshotPane(tool: tool, detail: detail)
        }
        return WalyProjectSnapshot.render(WalySnapshotInput(
            projectName: frame.currentProject?.name ?? "",
            panes: panes,
            focused: model.focused,
            circled: circled,
            pointed: pointed,
            docs: docs,
            screens: screens,
            flows: flows,
            linkedSite: stream?.buildCodeName ?? model.githubRepository,
            previewRunning: running,
            recent: memory.recent(projectID: projectID)
        ))
    }

    private static func perform(_ step: WalyAgentStep, request: String, session: Int, roomID: String,
                                projectID: String, frame: FrameModel, model: WorkspaceModel, waly: WalyController,
                                marks: [WalyElementEditor.Mark], stillWanted: () -> Bool) async -> WalyStepEffect {
        guard stillWanted() else { return .cancelled }
        let undoBefore = model.walyDocUndo?.applied.id
        switch step {
        case .open(let tool):
            model.request(tool)
            guard model.panes.tools.contains(tool) else {
                return .failed("Close a pane to make room for \(tool.title).")
            }
            return .ok("Opened \(tool.title)")
        case .close(let tool):
            model.close(tool)
            return .ok("Closed \(tool.title)")
        case .focus(let target, let id):
            return focus(target, id: id, roomID: roomID, frame: frame, model: model)
        case .readDoc(let id):
            guard let doc = document(id, in: model) else { return .failed("Unknown doc \(id).") }
            return .looked(doc.doc.body)
        case .writeDoc(let brief, _):
            if busy(frame) { return .failed("A design is already running.") }
            await WalyDocuments.write(brief, edit: false, roomID: roomID, frame: frame, model: model, waly: waly, session: session)
            return settled(undoBefore: undoBefore, model: model, waly: waly, stillWanted: stillWanted)
        case .editDoc(let id, let brief):
            guard let entry = document(id, in: model) else { return .failed("Unknown doc \(id).") }
            if busy(frame) { return .failed("A design is already running.") }
            guard await model.docs.flush(), model.docs.selectNow(entry.id) else {
                return .failed("That doc couldn't be opened.")
            }
            model.request(.docs)
            model.focused = .docs
            await WalyDocuments.write(brief, edit: true, roomID: roomID, frame: frame, model: model, waly: waly, session: session)
            return settled(undoBefore: undoBefore, model: model, waly: waly, stillWanted: stillWanted)
        case .designFlow(let brief, let title, let docIds, let reuseKeys, let endOn):
            guard let instruction = flowInstruction(brief, docIds: docIds, reuseKeys: reuseKeys, endOn: endOn,
                                                    frame: frame, model: model) else {
                return .failed("That flow names a doc or screen that isn't in the project.")
            }
            if busy(frame) { return .failed("A design is already running.") }
            await WalyDesign.designFlow(instruction, title: title, roomID: roomID, frame: frame, model: model,
                                        waly: waly, session: session, poll: .seconds(2))
            return settled(undoBefore: undoBefore, model: model, waly: waly, stillWanted: stillWanted)
        case .editScreen(let id, let brief):
            guard let screen = screen(id, in: frame.visibleStream?.screens ?? []) else {
                return .failed("Unknown screen \(id).")
            }
            if busy(frame) { return .failed("A design is already running.") }
            await WalyDesign.generate(brief, title: nil, screen: screen, roomID: roomID, frame: frame,
                                      model: model, waly: waly, session: session)
            return settled(undoBefore: undoBefore, model: model, waly: waly, stillWanted: stillWanted)
        case .makeBoard(let brief, let title):
            if busy(frame) { return .failed("A design is already running.") }
            await WalyDesign.board(request, title: title, brief: brief, roomID: roomID, frame: frame,
                                   model: model, waly: waly, session: session)
            return settled(undoBefore: undoBefore, model: model, waly: waly, stillWanted: stillWanted)
        case .draw(let brief):
            if busy(frame) { return .failed("A design is already running.") }
            await WalyDrawing.draw(brief, roomID: roomID, frame: frame, model: model, waly: waly, session: session)
            return settled(undoBefore: undoBefore, model: model, waly: waly, stillWanted: stillWanted)
        case .editElement(let edit):
            guard !marks.isEmpty else { return .failed("Circle the element to change.") }
            var fellBack = false
            await WalyElementEditor.perform(edit, marks: marks, session: session, frame: frame, model: model, waly: waly) { _ in
                fellBack = true
            }
            if !stillWanted() { return .cancelled }
            if fellBack { return .failed("No circled element to change.") }
            return settled(undoBefore: undoBefore, model: model, waly: waly, stillWanted: stillWanted)
        case .showSite:
            await WalyDevelopment.showSiteOnCanvas(frame: frame, model: model, waly: waly, session: session)
            return settled(undoBefore: undoBefore, model: model, waly: waly, stillWanted: stillWanted)
        case .ask(let question, let answers):
            return .asked(question: question, answers: answers)
        case .say(let text):
            waly.say(.init(text: text, style: .bubble))
            return .ok(text)
        }
    }

    private static func focus(_ target: String, id: String, roomID: String, frame: FrameModel, model: WorkspaceModel) -> WalyStepEffect {
        switch target {
        case "doc":
            guard let entry = document(id, in: model), model.docs.selectNow(entry.id) else {
                return .failed("Unknown doc \(id).")
            }
            model.request(.docs)
            guard model.panes.tools.contains(.docs) else { return .failed("Close a pane to make room for Docs.") }
            model.focused = .docs
            return .ok("Opened \(entry.title)")
        case "screen":
            guard let screen = screen(id, in: frame.visibleStream?.screens ?? []) else {
                return .failed("Unknown screen \(id).")
            }
            model.request(.canvas)
            guard model.panes.tools.contains(.canvas) else { return .failed("Close a pane to make room for Canvas.") }
            frame.focusWorkspaceScreen(screen.id, roomID: roomID)
            return .ok("Focused \(screen.name)")
        case "flow":
            guard let flow = flow(id, in: frame.visibleStream?.flows ?? []) else {
                return .failed("Unknown flow \(id).")
            }
            model.request(.canvas)
            guard model.panes.tools.contains(.canvas) else { return .failed("Close a pane to make room for Canvas.") }
            if let key = flow.plan.screens.first?.key,
               let screen = frame.visibleStream?.screens.first(where: { $0.screenKey == key }) {
                frame.focusWorkspaceScreen(screen.id, roomID: roomID)
            }
            return .ok("Focused \(flow.name)")
        default:
            return .failed("Unknown focus \(target).")
        }
    }

    /// The brief, then the docs and screens the plan named. Nil when an id or key is not in the project.
    private static func flowInstruction(_ brief: String, docIds: [String], reuseKeys: [String], endOn: String?,
                                        frame: FrameModel, model: WorkspaceModel) -> String? {
        var lines = [brief]
        let keys = knownScreenKeys(frame.visibleStream)
        for key in reuseKeys {
            guard keys.contains(key) else { return nil }
        }
        if !reuseKeys.isEmpty {
            lines.append("Reuse these existing screens and do not rebuild them: \(reuseKeys.joined(separator: ", ")).")
        }
        if let endOn {
            guard keys.contains(endOn) else { return nil }
            lines.append("End the flow on the existing screen \(endOn).")
        }
        // The flow builder keeps the first 4,000 characters of the instruction, so the
        // reuse and ending constraints stay ahead of the document text.
        for id in docIds {
            guard let entry = document(id, in: model) else { return nil }
            lines.append("Follow this document, \(entry.title) (\(id)):\n\(entry.doc.body)")
        }
        return lines.joined(separator: "\n\n")
    }

    private static func knownScreenKeys(_ stream: StreamSnapshot?) -> Set<String> {
        var keys = Set(stream?.screens.compactMap(\.screenKey) ?? [])
        for flow in stream?.flows ?? [] {
            for screen in flow.plan.screens { keys.insert(screen.key) }
        }
        return keys
    }

    private static func document(_ id: String, in model: WorkspaceModel) -> WorkspaceDocuments.Entry? {
        let needle = id.lowercased()
        return model.docs.documents.entries.first { $0.id.uuidString.lowercased() == needle }
    }

    private static func screen(_ id: String, in screens: [StreamScreen]) -> StreamScreen? {
        let needle = id.lowercased()
        return screens.first { $0.id.lowercased() == needle || $0.screenKey?.lowercased() == needle }
    }

    private static func flow(_ id: String, in flows: [StreamFlow]) -> StreamFlow? {
        let needle = id.lowercased()
        return flows.first { $0.id.lowercased() == needle || $0.name.lowercased() == needle }
    }

    private static func busy(_ frame: FrameModel) -> Bool {
        frame.visibleStream?.screens.contains { $0.updating } == true
    }

    /// A handler reports failure through the bubble. A saved doc revision and a site that
    /// still needs starting are the two successes that also leave Waly waiting.
    private static func settled(undoBefore: UUID?, model: WorkspaceModel, waly: WalyController,
                                stillWanted: () -> Bool) -> WalyStepEffect {
        guard stillWanted() else { return .cancelled }
        if model.developmentSetup == .siteNotRunning {
            return .ok("The site isn't running yet.")
        }
        if model.walyDocUndo?.applied.id != undoBefore {
            return .ok(waly.reply?.text ?? "Updated the doc")
        }
        if waly.state == .needsYou {
            let text = waly.reply?.text ?? "That step didn't work."
            model.walyQuestion = nil
            return .failed(text)
        }
        return .ok(waly.reply?.text ?? "Done")
    }

    private static func json(_ history: [WalyStepRecord]) -> String {
        let rows: [[String: Any]] = history.map { ["tool": $0.tool, "ok": $0.ok, "detail": $0.detail] }
        guard let data = try? JSONSerialization.data(withJSONObject: rows),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }
}
