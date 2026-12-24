import Foundation
import OrionAppCore

// Runs Waly's real router, project snapshot, plan → act loop, short memory and result line for the
// eval in apps/connector/src/evals/waly. One JSON object per line on stdin and stdout.
//
//   in   {"turn": {"request": …, "projectID": …}}
//   out  {"route": …}
//   out  {"need": "snapshot"}                       in  the fields of WalySnapshotInput
//   out  {"need": "plan", request, snapshot, …}     in  {"plan": <waly_step payload> | null}
//   out  {"need": "perform", "step": {…}}           in  {"effect": "ok", "detail": …, "name": …}
//   out  {"end": "finished", "result": …, …}
//
// A question is carried on with {"turn": {"request": …, "resume": history, "answer": button}}, or with
// "reply": words typed or spoken instead.
//
// Not covered, because it lives in the app target: capturing circles, the pane layout, polling, and
// the handlers that queue docs and designs. The eval stands in for those (world.ts).

func emit(_ body: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}

func receive() -> [String: Any]? {
    guard let line = readLine() else { return nil }
    return (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
}

func ask(_ body: [String: Any]) -> [String: Any] {
    emit(body)
    guard let answer = receive() else { exit(1) }
    return answer
}

/// The checks `WorkspaceScreen.onSend` makes before any model sees the words, in the same order.
func route(_ transcript: String) -> String {
    let intent = WalyIntent.parse(transcript)
    if WalyIntent.showsSiteOnCanvas(intent.rest) { return "show_site" }
    if WalyIntent.startsDevelopmentServer(intent.rest) { return "start_dev_server" }
    if WalyIntent.explainsRepository(intent.rest) { return "explain_repository" }
    if intent.rest.isEmpty, let tool = intent.tool { return "open_\(tool.rawValue)" }
    return "agent"
}

func string(_ value: Any?) -> String? { value as? String }
func rows(_ value: Any?) -> [[String: Any]] { value as? [[String: Any]] ?? [] }

@MainActor
func snapshot(_ world: [String: Any], recent: [WalyRecentRequest]) -> String {
    WalyProjectSnapshot.render(WalySnapshotInput(
        projectName: string(world["projectName"]) ?? "",
        panes: rows(world["panes"]).compactMap { row in
            string(row["tool"]).flatMap(WorkspaceTool.init(rawValue:)).map { WalySnapshotPane(tool: $0, detail: string(row["detail"])) }
        },
        focused: string(world["focused"]).flatMap(WorkspaceTool.init(rawValue:)),
        circled: world["circled"] as? [String] ?? [],
        pointed: string(world["pointed"]),
        docs: rows(world["docs"]).map {
            WalySnapshotDoc(id: string($0["id"]) ?? "", title: string($0["title"]) ?? "", text: string($0["text"]) ?? "",
                            isOpen: $0["isOpen"] as? Bool ?? false)
        },
        screens: rows(world["screens"]).map {
            WalySnapshotScreen(key: string($0["key"]) ?? "", name: string($0["name"]) ?? "",
                               formFactor: string($0["formFactor"]) ?? "mobile", flow: string($0["flow"]))
        },
        flows: rows(world["flows"]).map { WalySnapshotFlow(name: string($0["name"]) ?? "", screens: $0["screens"] as? [String] ?? []) },
        linkedSite: string(world["linkedSite"]),
        previewRunning: world["previewRunning"] as? Bool ?? false,
        recent: recent,
        jobs: rows(world["jobs"]).map { WalySnapshotJob(title: string($0["title"]) ?? "", tool: string($0["tool"]) ?? "") }
    ))
}

/// The step as JSON, for the eval to carry out in its made-up project.
func fields(_ step: WalyAgentStep) -> [String: Any] {
    var body: [String: Any] = ["tool": step.tool]
    switch step {
    case .open(let pane), .close(let pane): body["pane"] = pane.rawValue
    case .focus(let target, let id): body["target"] = target; body["id"] = id
    case .readDoc(let id): body["id"] = id
    case .writeDoc(let brief, let title), .createScreen(let brief, let title), .makeBoard(let brief, let title):
        body["brief"] = brief
        body["title"] = title
    case .editDoc(let id, let brief), .editScreen(let id, let brief): body["id"] = id; body["brief"] = brief
    case .designFlow(let brief, let title, let docIds, let reuseKeys, let endOn):
        body["brief"] = brief
        body["title"] = title
        body["docIds"] = docIds
        body["reuseKeys"] = reuseKeys
        body["endOn"] = endOn
    case .variations(let id, let brief, let count): body["id"] = id; body["brief"] = brief; body["count"] = count
    case .draw(let brief): body["brief"] = brief
    case .editElement(let edit):
        body["edit"] = ["kind": edit.kind.rawValue, "value": edit.value as Any? ?? NSNull(),
                        "position": edit.position?.rawValue as Any? ?? NSNull()]
    case .ask(let question, let answers): body["question"] = question; body["answers"] = answers
    case .say(let text): body["text"] = text
    case .showSite: break
    }
    return body
}

func effect(_ body: [String: Any]) -> WalyStepEffect {
    let note = WalyStepNote(string(body["detail"]) ?? "", name: string(body["name"]) ?? "")
    switch string(body["effect"]) {
    case "ok": return .ok(note)
    case "looked": return .looked(note.detail)
    case "asked": return .asked(question: note.detail, answers: body["answers"] as? [String] ?? [])
    case "cancelled": return .cancelled
    default: return .failed(note)
    }
}

var lastRan: [WalyAgentStep] = []
/// The question Waly is showing, with its buttons.
var asked: (question: String, buttons: [String]) = ("", [])

@MainActor
func run(_ turn: [String: Any], memory: WalyRecentMemory) async {
    let request = string(turn["request"]) ?? ""
    let project = string(turn["projectID"]) ?? "project"
    let route = turn["resume"] == nil ? route(request) : "agent"
    emit(["route": route])
    guard route == "agent" else { return }

    var said: [String] = []
    // An answered question resumes the same request with its history, as WalyAgent.resume does.
    var history = rows(turn["resume"]).map {
        WalyStepRecord(tool: string($0["tool"]) ?? "", ok: $0["ok"] as? Bool ?? false, detail: string($0["detail"]) ?? "")
    }
    if let answer = string(turn["answer"]) { history.append(WalyAgentLoop.answerRecord(answer)) }
    // What WalyAgent does with words typed or spoken while the question is showing.
    if let reply = string(turn["reply"]) {
        if let picked = WalyAgentLoop.offeredAnswer(reply, in: asked.buttons) {
            history.append(WalyAgentLoop.answerRecord(asked.buttons[picked]))
        } else {
            history.append(WalyAgentLoop.replyRecord(reply, question: asked.question, offered: asked.buttons))
        }
    }
    let stop = await WalyAgentLoop.run(
        request: request,
        snapshot: { snapshot(ask(["need": "snapshot"]), recent: memory.recent(projectID: project)) },
        plan: { request, snapshot, history, check in
            let steps = history.map { ["tool": $0.tool, "ok": $0.ok, "detail": $0.detail] as [String: Any] }
            let answer = ask(["need": "plan", "request": request, "snapshot": snapshot, "history": steps,
                              "check": check as Any? ?? NSNull()])
            return WalyStepPlan.parse(answer["plan"])
        },
        perform: { step in effect(ask(["need": "perform", "step": fields(step)])) },
        say: { said.append($0) },
        stillWanted: { true },
        history: history,
        // The app keeps these with the question it asked, and reads circled screens from the circle's ids.
        ran: turn["resume"] == nil ? [] : lastRan,
        circled: turn["circled"] as? [String] ?? [],
        isReply: turn["isReply"] as? Bool ?? false
    )
    lastRan = stop.ran
    var end: [String: Any] = [
        "said": said, "rounds": stop.budget.rounds,
        "history": stop.history.map { ["tool": $0.tool, "ok": $0.ok, "detail": $0.detail] as [String: Any] },
    ]
    switch stop.kind {
    case .taskFailed: end["end"] = "taskFailed"
    case .cancelled: end["end"] = "cancelled"
    case .finished:
        end["end"] = "finished"
        // The line the owner sees at the end. Null means WalyAgent.report has nothing to say.
        end["result"] = WalyResultSummary.message(for: stop.history)?.text as Any? ?? NSNull()
    case .waiting(let question, let answers):
        end["end"] = "waiting"
        end["question"] = question
        end["answers"] = answers
        asked = (question, [answers.first ?? "OK", answers.dropFirst().first ?? "Something else"] + answers.dropFirst(2))
    case .newRequest: end["end"] = "newRequest"
    case .answerUnplanned: end["end"] = "answerUnplanned"
    }
    // Same as WalyAgent.remember: the request's words and tool names, nothing Waly said.
    if stop.kind != .taskFailed, stop.kind != .newRequest, stop.kind != .answerUnplanned, !stop.history.isEmpty {
        let did = stop.history.map { $0.ok ? $0.tool : "\($0.tool) failed" }.joined(separator: ", ")
        memory.record(projectID: project, request: request, did: did)
    }
    emit(end)
}

let memory = WalyRecentMemory()
while let message = receive() {
    if let turn = message["turn"] as? [String: Any] { await run(turn, memory: memory) }
}
