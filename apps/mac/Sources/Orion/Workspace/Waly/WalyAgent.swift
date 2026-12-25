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
                    budget: WalyAgentBudget = .init(), ran: [WalyAgentStep] = [], wording: String? = nil,
                    newRequest: (@MainActor ((@MainActor () -> Void)?) async -> Void)? = nil,
                    askAgain: (@MainActor () -> Void)? = nil,
                    isReply: Bool = false) async -> Bool {
        waly.noteRun(session)
        defer { waly.endRun(session) }
        // What a builder is told the owner said: the request, and any later words of theirs.
        let wording = wording ?? request
        func stillWanted() -> Bool {
            !Task.isCancelled && !waly.isStopped(session)
                && frame.visibleStream?.roomID == roomID && frame.currentProject?.id == projectID
        }
        var multipleSteps = WalyAgentLoop.hasSeveralParts(request)
        let stop = await WalyAgentLoop.run(
            request: request,
            snapshot: { snapshot(roomID: roomID, projectID: projectID, frame: frame, model: model, waly: waly,
                                 circles: circles, pointedAt: pointedAt, memory: memory) },
            plan: { request, snapshot, history, check in
                guard stillWanted() else { return nil }
                waly.beginPlanning(session: session, request: request)
                defer { waly.endPlanning(session: session) }
                let historyJSON = json(history)
                let planned = await frame.routeWalyStep(request: request, snapshot: snapshot,
                                                        historyJSON: historyJSON, roomID: roomID, check: check)
                if let planned {
                    multipleSteps = multipleSteps || planned.steps.count > 1 || !history.isEmpty
                    let tools = planned.steps.map(\.tool).joined(separator: ", ")
                    WalyDebugLog.write("agent say=\(planned.say ?? "") steps=\(tools) done=\(planned.done)")
                }
                return planned
            },
            perform: { step in
                await perform(step, request: wording, multipleSteps: multipleSteps, session: session, roomID: roomID, projectID: projectID,
                              frame: frame, model: model, waly: waly, circles: circles.isEmpty ? pointedAt.map { [$0] } ?? [] : circles,
                              marks: marks, stillWanted: stillWanted)
            },
            say: { text in
                guard !waly.isStopped(session) else { return }
                // The end-of-request line speaks the answer with the result, so it is not replaced mid-sentence.
                waly.noteJobProgress(session: session, text, speak: false)
            },
            stillWanted: stillWanted,
            history: history,
            budget: budget,
            ran: ran,
            circled: WalyDesign.selectedScreens(circles: circles.isEmpty ? pointedAt.map { [$0] } ?? [] : circles,
                                                screens: frame.visibleStream?.screens ?? []).map(\.id),
            identity: { screen($0, in: frame.visibleStream?.screens ?? [])?.id.lowercased() ?? $0.lowercased() },
            isReply: isReply
        )
        switch stop.kind {
        case .taskFailed:
            waly.endJob(session: session)
            return false
        case .cancelled:
            remember(stop.history, request: request, projectID: projectID, memory: memory)
            waly.endJob(session: session)
            return true
        case .newRequest:
            waly.endJob(session: session)
            await newRequest?(askAgain)
            return true
        case .answerUnplanned:
            waly.endJob(session: session)
            guard !waly.isStopped(session) else { return true }
            let text = isReply ? "That didn’t go through, so I haven’t changed anything."
                : "That didn’t go through, so the rest isn’t done. Answer again to carry on."
            if waly.ownsFigure(session) {
                waly.say(.init(text: text, style: .bubble))
            } else {
                waly.note(text)
            }
            askAgain?()
            return true
        case .finished:
            remember(stop.history, request: request, projectID: projectID, memory: memory)
            report(stop.history, session: session, model: model, waly: waly)
            return true
        case .waiting(let question, let answers):
            remember(stop.history, request: request, projectID: projectID, memory: memory)
            waly.endJob(session: session)
            guard !waly.isStopped(session) else { return true }
            let primary = answers.first ?? "OK"
            let secondary = answers.dropFirst().first ?? "Something else"
            // Each button, and words typed or spoken instead, carry on from the same place. The
            // question can be asked again, for when the planner gives nothing back.
            func asking() -> WorkspaceModel.WalyQuestion {
                func again(_ session: Int) -> @MainActor () -> Void {
                    { WorkspaceScreen.offer(asking(), model: model, waly: waly, session: session) }
                }
                func pressed(_ answer: String) -> @MainActor (Int) async -> Void {
                    { next in
                        await resume(WalyAgentLoop.answerRecord(answer), request: request, session: next, roomID: roomID,
                                     projectID: projectID, frame: frame, model: model, waly: waly,
                                     circles: circles, pointedAt: pointedAt, marks: marks, memory: memory,
                                     history: stop.history, budget: stop.budget, ran: stop.ran, wording: wording,
                                     askAgain: again(next))
                    }
                }
                var ask = WorkspaceModel.WalyQuestion(message: question, button: primary, decline: secondary,
                                                      accept: pressed(primary), answer: pressed(secondary))
                ask.others = answers.dropFirst(2).map { (title: $0, choose: pressed($0)) }
                let shown = [primary, secondary] + answers.dropFirst(2)
                ask.resume = { typed in
                    guard frame.visibleStream?.roomID == roomID else {
                        // The question stays behind with the project chat it was asked in.
                        await typed.asNewRequest(nil)
                        return
                    }
                    var words = wording
                    var record: WalyStepRecord
                    if let picked = typed.picked {
                        record = WalyAgentLoop.answerRecord(shown[picked])
                    } else {
                        record = WalyAgentLoop.replyRecord(typed.text, question: question, offered: shown)
                        let added = "\(wording)\nThen the owner said: \(typed.text)"
                        if added.utf16.count <= 4_000 { words = added }
                    }
                    // The owner has spoken again, so there is room to plan for what they said.
                    var budget = stop.budget
                    budget.rounds = min(budget.rounds, WalyAgentLoop.maxRounds - 2)
                    budget.steps = min(budget.steps, WalyAgentLoop.maxSteps - 4)
                    // What was pointed at stays. A circle adds to it; where the mouse now rests does not.
                    await resume(record, request: request, session: typed.session, roomID: roomID,
                                 projectID: projectID, frame: frame, model: model, waly: waly,
                                 circles: circles + typed.circles, pointedAt: pointedAt,
                                 marks: marks + typed.marks, memory: memory, history: stop.history, budget: budget,
                                 ran: stop.ran, wording: words, newRequest: typed.asNewRequest,
                                 askAgain: again(typed.session))
                }
                return ask
            }
            WorkspaceScreen.offer(asking(), model: model, waly: waly, session: session)
            return true
        }
    }

    private static func resume(_ answer: WalyStepRecord, request: String, session: Int, roomID: String, projectID: String,
                               frame: FrameModel, model: WorkspaceModel, waly: WalyController,
                               circles: [WalyCircle], pointedAt: WalyCircle?, marks: [WalyElementEditor.Mark],
                               memory: WalyRecentMemory, history: [WalyStepRecord], budget: WalyAgentBudget,
                               ran: [WalyAgentStep], wording: String,
                               newRequest: (@MainActor ((@MainActor () -> Void)?) async -> Void)? = nil,
                               askAgain: @escaping @MainActor () -> Void) async {
        _ = await run(request: request, session: session, roomID: roomID, projectID: projectID,
                      frame: frame, model: model, waly: waly, circles: circles, pointedAt: pointedAt,
                      marks: marks, memory: memory, history: history + [answer],
                      budget: budget, ran: ran, wording: wording, newRequest: newRequest, askAgain: askAgain)
    }

    /// Says what the request changed. The summary stays with this job after the figure has moved on.
    static func report(_ history: [WalyStepRecord], session: Int, model: WorkspaceModel, waly: WalyController) {
        let owns = waly.ownsFigure(session)
        let asking = model.developmentSetup == .siteNotRunning || model.walyQuestion != nil
        let undo = model.walyDocUndo != nil
        guard !asking, let message = WalyResultSummary.message(for: history) else {
            let answer = history.last { $0.tool == "say" }?.detail
            finishQuietly(answer, owns: owns, succeeded: history.last?.ok == true, hold: asking || undo, session: session, waly: waly)
            return
        }
        // A doc edit stays on needs-you so the owner can undo it. Everything else can rest.
        waly.finishRequest(session: session, result: message, allowDone: owns && !undo,
                           failed: history.last?.ok == false)
    }

    private static func finishQuietly(_ answer: String?, owns: Bool, succeeded: Bool, hold: Bool, session: Int, waly: WalyController) {
        if !succeeded || hold {
            // The agent has stopped. Waiting for the owner is not a running job.
            waly.endJob(session: session)
            return
        }
        if let answer {
            waly.finishRequest(session: session, result: WalyResultMessage(text: answer, focus: .none), allowDone: owns)
            return
        }
        if owns, waly.state == .thinking || waly.state == .working || waly.state == .needsYou {
            waly.apply(.done)
            waly.endJob(session: session)
            return
        }
        waly.finishRequest(session: session, result: nil, allowDone: false)
    }

    private static func remember(_ history: [WalyStepRecord], request: String, projectID: String, memory: WalyRecentMemory) {
        guard !history.isEmpty else { return }
        let did = history.map { $0.ok ? $0.tool : "\($0.tool) failed" }.joined(separator: ", ")
        memory.record(projectID: projectID, request: request, did: did)
    }

    private static func snapshot(roomID: String, projectID: String, frame: FrameModel, model: WorkspaceModel,
                                 waly: WalyController, circles: [WalyCircle], pointedAt: WalyCircle?,
                                 memory: WalyRecentMemory) -> String {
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
        let circled = circles.map { WalyDesign.circleWords($0, screens: stream?.screens ?? []) }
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
            recent: memory.recent(projectID: projectID),
            jobs: waly.jobs.snapshotJobs()
        ))
    }

    private static func perform(_ step: WalyAgentStep, request: String, multipleSteps: Bool, session: Int, roomID: String,
                                projectID: String, frame: FrameModel, model: WorkspaceModel, waly: WalyController,
                                circles: [WalyCircle], marks: [WalyElementEditor.Mark], stillWanted: () -> Bool) async -> WalyStepEffect {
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
            guard await reserve(step, session: session, waly: waly, stillWanted: stillWanted) else {
                return .cancelled
            }
            await WalyDocuments.write(brief, edit: false, roomID: roomID, frame: frame, model: model, waly: waly,
                                     session: session, reports: false)
            let written = model.docs.current?.title ?? ""
            return settled(undoBefore: undoBefore, session: session, model: model, waly: waly, stillWanted: stillWanted,
                           name: written, focus: .docs)
        case .editDoc(let id, let brief):
            guard let entry = document(id, in: model) else { return .failed("Unknown doc \(id).") }
            guard await reserve(step, session: session, title: entry.title, waly: waly, stillWanted: stillWanted) else {
                return .cancelled
            }
            guard await model.docs.flush(), model.docs.selectNow(entry.id) else {
                waly.endJob(session: session)
                return .failed("That doc couldn't be opened.")
            }
            model.request(.docs)
            model.focused = .docs
            await WalyDocuments.write(brief, edit: true, roomID: roomID, frame: frame, model: model, waly: waly,
                                     session: session, reports: false)
            return settled(undoBefore: undoBefore, session: session, model: model, waly: waly, stillWanted: stillWanted,
                           name: entry.title, focus: .doc(entry.id.uuidString))
        case .createScreen(let brief, let title):
            guard await reserve(step, session: session, waly: waly, stillWanted: stillWanted) else {
                return .cancelled
            }
            await WalyDesign.createScreen(brief, title: title, roomID: roomID, frame: frame, model: model,
                                          waly: waly, session: session, reports: false)
            return settled(undoBefore: undoBefore, session: session, model: model, waly: waly, stillWanted: stillWanted,
                           name: title ?? "", focus: .canvas)
        case .variations(let id, let brief, let count):
            guard let screen = screen(id, in: frame.visibleStream?.screens ?? []) else {
                return .failed("Unknown screen \(id).")
            }
            guard await reserve(step, session: session, title: screen.name, waly: waly, stillWanted: stillWanted) else {
                return .cancelled
            }
            await WalyDesign.variations(brief, count: count, screen: screen, roomID: roomID, frame: frame,
                                        model: model, waly: waly, session: session, reports: false)
            return settled(undoBefore: undoBefore, session: session, model: model, waly: waly, stillWanted: stillWanted,
                           name: screen.name, focus: .canvas)
        case .designFlow(let brief, let title, let docIds, let reuseKeys, let endOn):
            guard let instruction = flowInstruction(brief, docIds: docIds, reuseKeys: reuseKeys, endOn: endOn,
                                                    frame: frame, model: model) else {
                return .failed("That flow names a doc or screen that isn't in the project.")
            }
            guard await reserve(step, session: session, waly: waly, stillWanted: stillWanted) else {
                return .cancelled
            }
            let made = await WalyDesign.designFlow(instruction, title: title, roomID: roomID, frame: frame, model: model,
                                                   waly: waly, session: session, poll: .seconds(2), reports: false)
            return settled(undoBefore: undoBefore, session: session, model: model, waly: waly, stillWanted: stillWanted,
                           name: made ?? title ?? "", focus: .canvas)
        case .editScreen(let id, let brief):
            guard let screen = screen(id, in: frame.visibleStream?.screens ?? []) else {
                return .failed("Unknown screen \(id).")
            }
            guard await reserve(step, session: session, title: screen.name, waly: waly, stillWanted: stillWanted) else {
                return .cancelled
            }
            await WalyDesign.generate(request, title: nil, screen: screen, roomID: roomID, frame: frame,
                                      model: model, waly: waly, session: session, reports: false,
                                      brief: brief, circles: circles, stepScoped: multipleSteps)
            return settled(undoBefore: undoBefore, session: session, model: model, waly: waly, stillWanted: stillWanted,
                           name: screen.name, focus: .screen(screen.id))
        case .makeBoard(let brief, let title):
            guard await reserve(step, session: session, waly: waly, stillWanted: stillWanted) else {
                return .cancelled
            }
            await WalyDesign.board(request, title: title, brief: brief, roomID: roomID, frame: frame,
                                   model: model, waly: waly, session: session, reports: false)
            return settled(undoBefore: undoBefore, session: session, model: model, waly: waly, stillWanted: stillWanted,
                           name: title ?? "", focus: .canvas)
        case .draw(let brief):
            guard await reserve(step, session: session, waly: waly, stillWanted: stillWanted) else {
                return .cancelled
            }
            await WalyDrawing.draw(brief, roomID: roomID, frame: frame, model: model, waly: waly, session: session,
                                   reports: false)
            return settled(undoBefore: undoBefore, session: session, model: model, waly: waly, stillWanted: stillWanted,
                           focus: .canvas)
        case .editElement(let edit):
            guard !marks.isEmpty else { return .failed("Circle the element to change.") }
            var fellBack = false
            await WalyElementEditor.perform(edit, marks: marks, session: session, frame: frame, model: model, waly: waly,
                                            reports: false) { _ in
                fellBack = true
            }
            if !stillWanted() { return .cancelled }
            if fellBack {
                // A design screen's element takes only text, colour and size directly. The rest is an edit of
                // its screen, with the circle showing where.
                guard let screen = WalyDesign.selectedScreen(circles: circles, screens: frame.visibleStream?.screens ?? []) else {
                    return .failed(WalyStepNote(WalyResultSummary.elementNeedsScreen))
                }
                let change = ["Change only the circled element:", edit.kind.rawValue, edit.snippet?.rawValue, edit.value,
                              edit.position?.rawValue].compactMap { $0 }.joined(separator: " ")
                return await perform(.editScreen(id: screen.id, brief: change), request: request, multipleSteps: multipleSteps,
                                     session: session, roomID: roomID, projectID: projectID, frame: frame, model: model,
                                     waly: waly, circles: circles, marks: marks, stillWanted: stillWanted)
            }
            return settled(undoBefore: undoBefore, session: session, model: model, waly: waly, stillWanted: stillWanted)
        case .showSite:
            await WalyDevelopment.showSiteOnCanvas(frame: frame, model: model, waly: waly, session: session, reports: false)
            return settled(undoBefore: undoBefore, session: session, model: model, waly: waly, stillWanted: stillWanted,
                           focus: .canvas)
        case .ask(let question, let answers):
            return .asked(question: question, answers: answers)
        case .say(let text):
            guard !waly.isStopped(session) else { return .cancelled }
            waly.noteJobProgress(session: session, text, speak: false)
            return .ok(WalyStepNote(text))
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

    /// Another request's job, not this session's planning chip. Nil when this step can start now.
    private static func blockedBySomeoneElse(session: Int, targets: [WalyJobTarget], jobs: WalyJobs) -> String? {
        let wanted = Set(targets.filter { !$0.id.isEmpty })
        if !wanted.isEmpty,
           let overlap = jobs.running.first(where: { $0.session != session && !Set($0.targets).isDisjoint(with: wanted) }) {
            return overlap.title
        }
        let others = jobs.running.filter { $0.session != session }
        if others.count >= WalyJobs.maxRunning, let oldest = others.first { return oldest.title }
        return nil
    }

    /// Waits when this step's screen, flow, or doc is already being built, or when three jobs are running.
    /// Starts the job before returning so the next request can see it.
    private static func reserve(_ step: WalyAgentStep, session: Int, title jobTitle: String? = nil,
                                waly: WalyController, stillWanted: () -> Bool) async -> Bool {
        guard var job = step.backgroundJob else { return true }
        if let jobTitle {
            let trimmed = jobTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { job.title = trimmed }
        }
        let owns = { waly.ownsFigure(session) }
        var ticket: UUID?
        var told = false
        while stillWanted() {
            // Planning already holds this session's chip. A build that isn't blocked takes that chip.
            if waly.jobs.running.contains(where: { $0.session == session }),
               blockedBySomeoneElse(session: session, targets: job.targets, jobs: waly.jobs) == nil {
                if let ticket { waly.jobs.drop(id: ticket) }
                waly.beginJob(session: session, title: job.title, tool: job.tool, targets: job.targets, progress: job.title)
                return true
            }
            if let ticket {
                if waly.jobs.nextToStart()?.id == ticket,
                   waly.beginJob(session: session, title: job.title, tool: job.tool, targets: job.targets, progress: job.title) {
                    waly.jobs.drop(id: ticket)
                    return true
                }
            } else if case .start = waly.jobs.admission(targets: job.targets), waly.jobs.nextToStart() == nil {
                if waly.beginJob(session: session, title: job.title, tool: job.tool, targets: job.targets, progress: job.title) {
                    return true
                }
            } else if ticket == nil {
                let queued = waly.jobs.enqueue(session: session, title: job.title, tool: job.tool, targets: job.targets)
                ticket = queued.id
                if !told, owns(), let blocking = waly.jobs.blockingTitle(for: job.targets) {
                    told = true
                    waly.say(.init(text: "I'll do that once \(blocking) finishes", style: .bubble))
                }
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        if let ticket { waly.jobs.drop(id: ticket) }
        return false
    }

    /// A handler reports failure through the bubble. A saved doc revision and a site that
    /// still needs starting are the two successes that also leave Waly waiting. A success has no
    /// detail here: the bubble still shows the progress line, and `WalyResultSummary` states the outcome.
    private static func settled(undoBefore: UUID?, session: Int, model: WorkspaceModel, waly: WalyController,
                                stillWanted: () -> Bool, name: String = "", focus: WalyResultFocus = .none) -> WalyStepEffect {
        func note(_ detail: String, failed: Bool) -> WalyStepEffect {
            let built = WalyStepNote(detail, name: name, focus: focus)
            return failed ? .failed(built) : .ok(built)
        }
        guard stillWanted() else { return .cancelled }
        if let failure = waly.takeJobFailure(session: session) {
            if waly.isCurrent(session), waly.state == .needsYou {
                model.walyQuestion = nil
                waly.clearPrompt()
            }
            return note(failure, failed: true)
        }
        if model.developmentSetup == .siteNotRunning {
            return note(WalyResultSummary.siteNotRunning, failed: false)
        }
        if model.walyDocUndo?.applied.id != undoBefore { return note("", failed: false) }
        if waly.isCurrent(session), waly.state == .needsYou {
            let text = waly.reply?.text ?? "That step didn't work."
            model.walyQuestion = nil
            waly.clearPrompt()
            return note(text, failed: true)
        }
        return note("", failed: false)
    }

    private static func json(_ history: [WalyStepRecord]) -> String {
        let rows: [[String: Any]] = history.map { ["tool": $0.tool, "ok": $0.ok, "detail": $0.detail] }
        guard let data = try? JSONSerialization.data(withJSONObject: rows),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }
}
