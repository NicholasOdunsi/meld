import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
final class FakeFrameCommander: FrameCommanding {
    var routeResult: StarRouteChoice = .new
    var routeCalls: [(body: String, arguments: [String: any Sendable])] = []
    func callStarRoute(_ functionBody: String, arguments: [String: any Sendable]) async -> StarRouteChoice {
        routeCalls.append((functionBody, arguments))
        return routeResult
    }
    var stepReplies: [WalyStepPlan] = []
    var stepCalls: [[String: any Sendable]] = []
    func callWalyStep(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyStepPlan? {
        stepCalls.append(arguments)
        return stepReplies.isEmpty ? nil : stepReplies.removeFirst()
    }

    var actionReplies: [WalyActionChoice] = []
    var actionCalls: [[String: any Sendable]] = []
    func callWalyAction(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyActionChoice {
        actionCalls.append(arguments)
        return actionReplies.isEmpty ? .fallback : actionReplies.removeFirst()
    }

    var drawingReplies: [WalyDrawingStatus] = []
    var drawingCalls: [[String: any Sendable]] = []
    func callWalyDrawing(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyDrawingStatus {
        drawingCalls.append(arguments)
        return drawingReplies.isEmpty ? .parse(nil) : drawingReplies.removeFirst()
    }

    var docReplies: [WalyDocStatus] = []
    var docCalls: [[String: any Sendable]] = []
    var onDocCall: (([String: any Sendable]) -> Void)?
    func callWalyDoc(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyDocStatus {
        docCalls.append(arguments)
        onDocCall?(arguments)
        return docReplies.isEmpty ? .parse(nil) : docReplies.removeFirst()
    }

    var designReplies: [WalyDesignStatus] = []
    var designCalls: [[String: any Sendable]] = []
    var onDesignCall: (([String: any Sendable]) -> Void)?
    func callWalyDesign(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyDesignStatus {
        designCalls.append(arguments)
        onDesignCall?(arguments)
        return designReplies.isEmpty ? .parse(nil) : designReplies.removeFirst()
    }

    var flowReplies: [WalyDesignFlowStatus] = []
    var flowCalls: [[String: any Sendable]] = []
    var onFlowCall: (([String: any Sendable]) -> Void)?
    func callWalyDesignFlow(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyDesignFlowStatus {
        flowCalls.append(arguments)
        onFlowCall?(arguments)
        return flowReplies.isEmpty ? .parse(nil) : flowReplies.removeFirst()
    }

    var stringReplies: [String?] = []
    var stringCalls: [(body: String, arguments: [String: any Sendable])] = []
    func callString(_ functionBody: String, arguments: [String: any Sendable]) async -> String? {
        stringCalls.append((functionBody, arguments))
        return stringReplies.isEmpty ? nil : stringReplies.removeFirst()
    }

    var calls: [(body: String, arguments: [String: any Sendable])] = []
    var loads: [String] = []
    var result: FrameCallResult = .ok(path: nil)
    var onFrameCall: ((String) -> Void)?

    func callFrame(_ functionBody: String, arguments: [String: any Sendable]) async -> FrameCallResult {
        calls.append((functionBody, arguments))
        onFrameCall?(functionBody)
        return functionBody.contains("navigate") ? navigateResult : result
    }

    var navigateResult: FrameCallResult = .ok(path: nil)

    func load(path: String) { loads.append(path) }

    func navigatedPaths() -> [String] {
        calls.filter { $0.body.contains("navigate") }.compactMap { $0.arguments["path"] as? String }
    }
}

@MainActor
struct FrameModelTests {
    @Test func liveOpenRetriesOlderSitesWithoutTheNewFields() async throws {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(snapshot("/rooms/main"))
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
        ])))
        let refused = #"{"status":"error","message":"Something went wrong. Try again."}"#
        let ok = #"{"status":"ok","session":"abc","document":"<main>Hi</main>","kind":"html","files":{"index.html":"<main>Hi</main>"},"entry":"index.html","editable":true}"#
        commander.stringReplies = [refused, refused, ok]
        let result = await frame.liveOpen(roomID: "main", boardScreenID: "screen", boardHTML: nil,
                                          versionID: UUID().uuidString, urgent: true, external: true, documentless: true)
        #expect(result == LiveOpenResult.parse(ok))
        let calls = commander.stringCalls.compactMap { $0.arguments["input"] as? [String: Any] }
        try #require(calls.count == 3)
        #expect(calls[0]["runtime"] as? String == "external")
        #expect(calls[0]["documentless"] as? Bool == true)
        #expect(Set(calls[1].keys) == ["roomId", "boardScreenId", "priority", "versionId"])
        #expect(Set(calls[2].keys) == ["roomId", "boardScreenId"])
    }

    @Test func walyOpensCanvasAndReportsADrawingAfterItSaves() async throws {
        // The web Canvas confirms a drawing through applyWalyDrawing. The switch now
        // defaults on, so this test asks for the web path instead of holding a stored
        // false across the awaits below, where other tests could read or restore it.
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(snapshot("/rooms/main"))
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
        ])))
        let model = frame.workspace(for: "p1")
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        commander.drawingReplies = [.queued("drawing-task"), .saved]
        await WalyDrawing.draw("Sketch the sign-up flow", roomID: "main", frame: frame, model: model,
                               waly: waly, session: waly.session, native: false)
        #expect(commander.drawingCalls.first?["instruction"] as? String == "Sketch the sign-up flow")
        #expect(commander.drawingCalls.last?["taskId"] as? String == "drawing-task")
        #expect(model.panes.tools.contains(.canvas))
        #expect(waly.state == .done)
        #expect(waly.reply?.text == "Added your drawing to Canvas")
    }

    @Test func walyReadsLegacyDocumentsAndRejectsOversizedHTML() {
        let legacy = ["title": "Plan", "markdown": "# Welcome"]
        #expect(WalyDocStatus.parse(["status": "ready", "document": legacy] as [String: Any])
                == .ready(.init(title: "Plan", body: "# Welcome")))
        var oversized = legacy
        oversized["html"] = String(repeating: "x", count: 30_001)
        guard case .failed = WalyDocStatus.parse(["status": "ready", "document": oversized] as [String: Any]) else {
            Issue.record("An oversized fragment should never replace a draft")
            return
        }
    }

    @Test func walyWritesNewDocsAndUndoRestoresTheExactPreviousDraft() async throws {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(snapshot("/rooms/main"))
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
        ])))
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WorkspaceDocStore(root: root)
        let model = WorkspaceModel(projectID: "p1", docStore: store)
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        let original = WorkspaceDoc(title: "Existing", body: "Original")
        #expect(model.docs.create(original))

        waly.apply(.tap)
        waly.apply(.tap)
        let html = "<h1>Onboarding</h1><p>Welcome.</p>"
        let generated = WorkspaceDoc(title: "Plan", body: "Onboarding\n\nWelcome.", html: html)
        commander.docReplies = [.queued("create"), .parse([
            "status": "ready",
            "document": ["title": generated.title, "markdown": generated.body, "html": html],
        ] as [String: Any])]
        await WalyDocuments.write("Write an onboarding plan", edit: false, roomID: "main",
                                  frame: frame, model: model, waly: waly, session: waly.session)
        #expect(commander.docCalls.first?["current"] is NSNull)
        #expect(model.panes.tools.contains(.docs))
        #expect(store.loadDocuments(projectID: "p1").entries.map(\.doc) == [original, generated])
        let opened = try #require(model.docs.current)

        waly.apply(.tap)
        waly.apply(.tap)
        let formatted = #"<h1>Onboarding</h1><p><strong><span style="color: blue">Welcome.</span></strong></p>"#
        commander.docReplies = [.queued("edit"), .ready(.init(title: "Plan", body: generated.body, html: formatted))]
        await WalyDocuments.write("Make Welcome bold and blue", edit: true, roomID: "main",
                                  frame: frame, model: model, waly: waly, session: waly.session)
        #expect((commander.docCalls[2]["current"] as? [String: String])?["markdown"] == generated.body)
        #expect((commander.docCalls[2]["current"] as? [String: String])?["html"] == generated.html)
        #expect(model.docs.current?.id == opened.id)
        #expect(model.docs.current?.doc == .init(title: "Plan", body: generated.body, html: formatted))
        let earlier = try #require(model.docs.documents.entries.first)
        model.docs.select(earlier.id)
        #expect(model.walyDocUndo == nil)
        WalyDocuments.undo(model: model, waly: waly)
        #expect(model.docs.current == earlier)
        model.docs.select(opened.id)
        #expect(model.docs.current?.doc.html == formatted)
        WalyDocuments.undo(model: model, waly: waly)
        #expect(model.docs.current == opened)
        #expect(store.loadDocuments(projectID: "p1").selected == opened)

        waly.apply(.tap)
        waly.apply(.tap)
        commander.docReplies = [.queued("edit"), .ready(.init(title: "Plan", body: "Stale revision"))]
        commander.onDocCall = { args in
            if args["taskId"] as? String == "edit" {
                model.docs.replace(opened, with: .init(title: "Plan", body: "Typed during generation"))
            }
        }
        await WalyDocuments.write("Revise the draft again", edit: true, roomID: "main",
                                  frame: frame, model: model, waly: waly, session: waly.session)
        commander.onDocCall = nil
        #expect(model.docs.current?.doc.body == "Typed during generation")
        #expect(model.walyDocUndo == nil)
    }

    @Test func failedVariationsAndNewScreensShowTheErrorFaceOnTheScreen() async throws {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(snapshot("/rooms/main"))
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
        ])))
        let model = frame.workspace(for: "p1")
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        let screen = StreamScreen(id: "settings", name: "Settings", state: .built, versionID: "first",
                                  formFactor: "desktop", createdAt: .now, updating: false)

        waly.apply(.tap)
        waly.apply(.tap)
        commander.designReplies = [.queued("options"), .failed("The design finished without a usable screen. Try again.")]
        await WalyDesign.variations("3 options", count: 3, screen: screen, roomID: "main", frame: frame,
                                    model: model, waly: waly, session: waly.session, poll: .zero)
        #expect(waly.expression == .error)
        #expect(waly.target == .screen(id: screen.id, elementID: nil, selection: nil))

        waly.apply(.tap)
        waly.apply(.tap)
        commander.designReplies = [.failed("Waly couldn’t reach the screen generator. Try again.")]
        await WalyDesign.createScreen("A login page", title: "Login", roomID: "main", frame: frame,
                                      model: model, waly: waly, session: waly.session, poll: .zero)
        #expect(waly.expression == .error)
    }

    /// A circle on an element of an open screen knows the screen by id, and its words don't name it.
    @Test func theCircledLineNamesTheScreenItsWordsLeaveOut() {
        let screen = StreamScreen(id: "s1", name: "Login", state: .built, versionID: "first",
                                  formFactor: "mobile", createdAt: .now, updating: false, screenKey: "login")
        let button = "button \u{201C}Continue\u{201D}"
        #expect(WalyDesign.circleWords(WalyCircle(tool: .canvas, detail: button, screenID: "s1"), screens: [screen])
                == "Canvas \(button); the screen \u{201C}Login\u{201D}")
        let named = WalyCircle(tool: .canvas, detail: "the screen \u{201C}Login\u{201D}", screenID: "s1")
        #expect(WalyDesign.circleWords(named, screens: [screen]) == "Canvas the screen \u{201C}Login\u{201D}")
        #expect(WalyDesign.circleWords(WalyCircle(tool: .browser, detail: button), screens: [screen]) == "Browser \(button)")
    }

    @Test func aPartlyBuiltFlowSaysHowMuchWasBuilt() async throws {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(snapshot("/rooms/main"))
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
        ])))
        let model = frame.workspace(for: "p1")
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        commander.flowReplies = [.queued(flowID: "f1", taskID: "t1"),
                                 .ready(flowID: "f1", name: "Onboarding", screenIDs: ["a", "b", "c"], total: 5)]
        let made = await WalyDesign.designFlow("Design onboarding", title: "Onboarding", roomID: "main", frame: frame,
                                               model: model, waly: waly, session: waly.session, poll: .zero,
                                               reports: false)
        #expect(made == "Onboarding (3 of 5 built)")
        let record = WalyResultSummary.record(
            step: .designFlow(brief: "Onboarding.", title: "Onboarding", docIds: [], reuseKeys: [], endOn: nil),
            ok: true, note: WalyStepNote("", name: made ?? ""))
        #expect(record.detail == "Added Onboarding (3 of 5 built) to Canvas")
    }

    @Test func walyDesignQueuesAPrototypeAndRevisesOnlyTheCircledScreen() async throws {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(snapshot("/rooms/main"))
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
        ])))
        let model = frame.workspace(for: "p1")
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        let screen = StreamScreen(id: "settings", name: "Settings", state: .built, versionID: "first",
                                  formFactor: "desktop", createdAt: .now, updating: false)
        let other = StreamScreen(id: "profile", name: "Profile", state: .built, versionID: "other",
                                 formFactor: "desktop", createdAt: .now, updating: false)
        let circle = WalyCircle(tool: .canvas, detail: "design screen", screenID: screen.id)
        let ambiguous = WalyCircle(tool: .canvas, detail: nil, screenID: other.id)
        #expect(WalyDesign.selectedScreen(circles: [circle, ambiguous], screens: [screen, other]) == nil)
        let selected = try #require(WalyDesign.selectedScreen(circles: [circle], screens: [screen, other]))

        waly.apply(.tap)
        waly.apply(.tap)
        // Something new is planned as a flow (here a one-screen flow); only a circled screen
        // goes through designScreen.
        commander.flowReplies = [.queued(flowID: "flow", taskID: "plan"),
                                 .ready(flowID: "flow", name: "Settings", screenIDs: [screen.id], total: 1)]
        await WalyDesign.generate("Design settings", title: "Settings", screen: nil, roomID: "main",
                                  frame: frame, model: model, waly: waly, session: waly.session, poll: .zero)
        #expect(commander.flowCalls.first?["instruction"] as? String == "Design settings")
        #expect(commander.designCalls.isEmpty)
        #expect(model.panes.tools.contains(.canvas))
        #expect(frame.workspaceScreenFocus?.screenID == screen.id)

        waly.apply(.tap)
        waly.apply(.tap)
        commander.designReplies = [.queued("edit"), .ready(screenID: screen.id, promoted: true, versionID: nil)]
        await WalyDesign.generate("Make the header bigger", title: nil, screen: selected, roomID: "main",
                                  frame: frame, model: model, waly: waly, session: waly.session)
        #expect(commander.designCalls[0]["screenId"] as? String == screen.id)
        #expect(commander.designCalls[0]["instruction"] as? String == "Make the header bigger")
        #expect(frame.workspaceScreenFocus?.screenID == screen.id)
    }

    @Test func twoCircledScreensAreEachUpdated() async throws {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(snapshot("/rooms/main"))
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
        ])))
        let model = frame.workspace(for: "p1")
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        let screen = StreamScreen(id: "settings", name: "Settings", state: .built, versionID: "first",
                                  formFactor: "desktop", createdAt: .now, updating: false)
        let other = StreamScreen(id: "profile", name: "Profile", state: .built, versionID: "other",
                                 formFactor: "desktop", createdAt: .now, updating: false)
        let chosen = WalyDesign.selectedScreens(circles: [
            WalyCircle(tool: .canvas, detail: "the screen \u{201C}Settings\u{201D}", screenID: screen.id),
            WalyCircle(tool: .canvas, detail: "the screen \u{201C}Profile\u{201D}", screenID: other.id),
        ], screens: [screen, other])
        #expect(chosen.map(\.id) == [screen.id, other.id])
        let covered = WalyCircle(tool: .canvas, detail: "both", screenIDs: [other.id, screen.id])
        #expect(WalyDesign.selectedScreens(circles: [covered], screens: [screen, other]).map(\.id) == [other.id, screen.id])

        final class Heard { var lines: [String] = [] }
        let heard = Heard()
        waly.speaker = { heard.lines.append($0) }
        waly.apply(.tap)
        waly.apply(.tap)
        commander.designReplies = [
            .queued("edit-1"), .ready(screenID: screen.id, promoted: true, versionID: nil),
            .queued("edit-2"), .ready(screenID: other.id, promoted: true, versionID: nil),
        ]
        await WalyDesign.editScreens("Make the button blue", screens: chosen, roomID: "main",
                                     frame: frame, model: model, waly: waly, session: waly.session, poll: .zero)
        #expect(commander.designCalls.count == 4)
        #expect(commander.designCalls[0]["screenId"] as? String == screen.id)
        #expect(commander.designCalls[2]["screenId"] as? String == other.id)
        #expect(commander.designCalls[0]["instruction"] as? String == "Make the button blue")
        #expect(commander.designCalls[2]["instruction"] as? String == "Make the button blue")
        #expect(heard.lines.contains { $0.hasPrefix("Updating 2 screens") })
    }

    @Test func walyOffersToRunTheSiteAndContinuesToCanvas() async throws {
        let frame = FrameModel()
        frame.update(snapshot("/rooms/main"))
        let date = "2026-11-27T10:00:00.000Z"
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "buildCodeName": "acme/shop",
            "messages": [[
                "id": "preview-request", "authorKind": "human", "authorName": "Ada",
                "text": WalyDevelopment.preparationPrompt, "createdAt": date,
            ]],
            "stars": [[
                "id": "prep-star", "sourceMessageId": "preview-request", "title": "Prepare the website",
                "status": "done", "createdAt": date, "build": ["step": "Completed"],
            ]],
        ])))
        let model = frame.workspace(for: "p1")
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        await WalyDevelopment.showSiteOnCanvas(frame: frame, model: model, waly: waly, session: waly.session)
        #expect(model.developmentSetup == .siteNotRunning)
        #expect(model.setupPurpose == .canvas)
        #expect(!model.panes.tools.contains(.canvas))

        let url = try #require(URL(string: "http://127.0.0.1:3000/"))
        await WalyDevelopment.open(frame: frame, model: model, waly: waly, session: waly.session,
                                   purpose: .canvas, startPreview: { id in
            #expect(id == "prep-star")
            return url
        })
        #expect(model.developmentSetup == nil)
        #expect(model.panes.tools.contains(.canvas))
        #expect(frame.canvasPreviews.map(\.url) == [url])
        #expect(frame.canvasPreviewFocus?.starID == "prep-star")
    }

    @Test func pastedRepositoryOpensItsPreparedWorktreeInsideBrowser() async throws {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(snapshot("/rooms/main"))
        let fields: [String: Any] = [
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
        ]
        frame.updateStream(try #require(StreamSnapshot.decode(fields)))
        let model = frame.workspace(for: "p1")
        model.receive(DropClassifier.classify(text: "https://github.com/acme/shop"))
        let preview = try #require(URL(string: "http://127.0.0.1:3212/"))
        let date = "2026-11-27T10:00:00.000Z"
        var linked = fields
        linked["buildCodeName"] = "acme/shop"
        var prepared = linked
        prepared["messages"] = [[
            "id": "preview-request", "authorKind": "human", "authorName": "Ada",
            "text": WalyDevelopment.preparationPrompt, "createdAt": date,
        ]]
        prepared["stars"] = [[
            "id": "prep-star", "sourceMessageId": "preview-request", "title": "Prepare the website",
            "status": "done", "createdAt": date, "build": ["step": "Completed"],
        ]]
        let linkedSnapshot = try #require(StreamSnapshot.decode(linked))
        let preparedSnapshot = try #require(StreamSnapshot.decode(prepared))
        var awaiting = prepared
        awaiting["stars"] = [[
            "id": "prep-star", "sourceMessageId": "preview-request", "title": "Prepare the website",
            "status": "needs_you", "createdAt": date,
            "build": ["approval": ["id": "approval-1", "summary": "Install project dependencies"]],
        ]]
        let awaitingSnapshot = try #require(StreamSnapshot.decode(awaiting))
        commander.onFrameCall = { [weak frame] body in
            if body.contains(".linkBuildCode") { frame?.updateStream(linkedSnapshot) }
            if body.contains(".post") { frame?.updateStream(awaitingSnapshot) }
            if body.contains(".answerBuildApproval") { frame?.updateStream(preparedSnapshot) }
        }
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        await WalyDevelopment.open(frame: frame, model: model, waly: waly, session: waly.session) { _ in
            Issue.record("The preview started before the Build approval.")
            return nil
        }
        #expect(model.developmentSetup == .awaitingBuild)
        #expect(model.setupStarID == "prep-star")
        #expect(model.panes.tools.isEmpty)
        #expect(waly.state == .needsYou)
        #expect(await frame.answerBuildApproval(starID: "prep-star", requestID: "approval-1", approve: true))
        model.sentApprovalID = "approval-1"
        waly.apply(.tap)
        waly.apply(.tap)
        let setup = Task {
            await WalyDevelopment.open(frame: frame, model: model, waly: waly, session: waly.session) { starID in
                #expect(starID == "prep-star")
                #expect(model.developmentSetup == .starting)
                return preview
            }
        }
        defer { setup.cancel() }
        let deadline = ContinuousClock.now + .seconds(3)
        while model.developmentSetup != .loading, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(model.developmentSetup == .loading)
        #expect(waly.state == .working)
        model.loadedBrowserPageURL = preview
        await setup.value
        let link = try #require(commander.calls.first(where: { $0.body.contains(".linkBuildCode") }))
        #expect((link.arguments["target"] as? [String: String])?["repository"] == "acme/shop")
        let builds = commander.calls.filter { $0.arguments["build"] as? Bool == true }
        #expect(builds.count == 1)
        #expect(model.browserURL == preview)
        #expect(model.panes.tools.contains(.browser))
        #expect(waly.state == .done)
        #expect(model.developmentSetup == nil)

        model.browserPageURL = try #require(URL(string: "http://127.0.0.1:3212/checkout?session=private"))
        waly.apply(.tap)
        waly.apply(.tap)
        await WorkspaceScreen.sendToWaly("Make this blue", frame: frame, waly: waly, session: waly.session, model: model,
                                         circles: [WalyCircle(tool: .browser, detail: "button “Sign up”")],
                                         extraAttachmentIDs: [])
        #expect(commander.calls.last?.arguments["starTaskId"] as? String == "prep-star")
        let sentText = try #require(commander.calls.last?.arguments["body"] as? String)
        #expect(sentText.contains("Preview page: /checkout."))
        #expect(sentText.contains("Circled: Browser button “Sign up”."))
        #expect(!sentText.contains("session=private"))
        model.browserPageURL = URL(string: "https://github.com/acme/shop")
        #expect(model.activeDevelopmentPreview(roomID: "main") == nil)
    }

    @Test func explainTheCodeShowsTheAnswerAndStartsNoServer() async throws {
        let frame = FrameModel()
        frame.commander = FakeFrameCommander()
        frame.update(snapshot("/rooms/main"))
        let date = "2026-11-27T10:00:00.000Z"
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "buildCodeName": "acme/shop",
            "messages": [[
                "id": "explain-request", "authorKind": "human", "authorName": "Ada",
                "text": WalyDevelopment.explanationPrompt, "createdAt": date,
            ]],
            "stars": [[
                "id": "explain-star", "sourceMessageId": "explain-request", "title": "Explain the repo",
                "status": "done", "createdAt": date,
                "build": ["step": "Completed",
                          "reply": "I’ll read the repo.\n\nA shop built with React. It has a website you can run."],
            ]],
        ])))
        let model = frame.workspace(for: "p1")
        model.receive(DropClassifier.classify(text: "https://github.com/acme/shop"))
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        await WalyDevelopment.open(frame: frame, model: model, waly: waly, session: waly.session, purpose: .explain) { _ in
            Issue.record("Explaining must not start the site.")
            return nil
        }
        #expect(model.developmentSetup == .explained("A shop built with React. It has a website you can run."))
        #expect(model.setupPurpose == .explain)
        #expect(model.panes.tools.isEmpty)
        #expect(waly.state == .needsYou)
        #expect(model.stagedLink != nil)
    }

    private func approvalSnapshot(_ summary: String) throws -> StreamSnapshot {
        let date = "2026-11-27T10:00:00.000Z"
        return try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "buildCodeName": "acme/shop",
            "messages": [[
                "id": "preview-request", "authorKind": "human", "authorName": "Ada",
                "text": WalyDevelopment.preparationPrompt, "createdAt": date,
            ]],
            "stars": [[
                "id": "prep-star", "sourceMessageId": "preview-request", "title": "Prepare the website",
                "status": "needs_you", "createdAt": date,
                "build": ["approval": ["id": "approval-1", "summary": summary]],
            ]],
        ]))
    }

    @Test func approveAllAnswersLaterSetupApprovalsButNotRiskyOnes() async throws {
        for (summary, answered) in [("May I install this project’s npm dependencies?", 1),
                                    ("May I delete the node_modules folder outside the worktree?", 0)] {
            let frame = FrameModel()
            let commander = FakeFrameCommander()
            frame.commander = commander
            frame.update(snapshot("/rooms/main"))
            frame.updateStream(try approvalSnapshot(summary))
            let model = frame.workspace(for: "p1")
            model.receive(DropClassifier.classify(text: "https://github.com/acme/shop"))
            model.approveAllStarID = "prep-star"
            let waly = WalyController(listener: FakeListener(), cursor: { _ in })
            waly.apply(.tap)
            waly.apply(.tap)
            WalyDevelopment.settleTimeout = .milliseconds(300)
            defer { WalyDevelopment.settleTimeout = .seconds(240) }
            await WalyDevelopment.open(frame: frame, model: model, waly: waly, session: waly.session) { _ in nil }
            #expect(commander.calls.filter { $0.body.contains(".answerBuildApproval") }.count == answered, "\(summary)")
        }
    }

    @Test func withoutApproveAllAnEverydayApprovalStillAsks() async throws {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(snapshot("/rooms/main"))
        frame.updateStream(try approvalSnapshot("May I install this project’s npm dependencies?"))
        let model = frame.workspace(for: "p1")
        model.receive(DropClassifier.classify(text: "https://github.com/acme/shop"))
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        await WalyDevelopment.open(frame: frame, model: model, waly: waly, session: waly.session) { _ in nil }
        #expect(commander.calls.filter { $0.body.contains(".answerBuildApproval") }.isEmpty)
        #expect(model.developmentSetup == .awaitingBuild)
    }

    @Test func readOnlySetupApprovalIsAnsweredWithoutAsking() async throws {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(snapshot("/rooms/main"))
        let date = "2026-11-27T10:00:00.000Z"
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "buildCodeName": "acme/shop",
            "messages": [[
                "id": "preview-request", "authorKind": "human", "authorName": "Ada",
                "text": WalyDevelopment.preparationPrompt, "createdAt": date,
            ]],
            "stars": [[
                "id": "prep-star", "sourceMessageId": "preview-request", "title": "Prepare the website",
                "status": "needs_you", "createdAt": date,
                "build": ["approval": ["id": "approval-1", "summary": "[local path] -lc \"pwd && rg --files | sed -n '1,160p'\""]],
            ]],
        ])))
        let model = frame.workspace(for: "p1")
        model.receive(DropClassifier.classify(text: "https://github.com/acme/shop"))
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        WalyDevelopment.settleTimeout = .milliseconds(300)
        defer { WalyDevelopment.settleTimeout = .seconds(240) }
        await WalyDevelopment.open(frame: frame, model: model, waly: waly, session: waly.session) { _ in nil }
        let answers = commander.calls.filter { $0.body.contains(".answerBuildApproval") }
        #expect(answers.count == 1)
        #expect(answers.first?.arguments["decision"] as? String == "accept")
    }

    @Test func unappliedSetupApprovalReturnsToApproveAndDecline() async throws {
        let frame = FrameModel()
        frame.commander = FakeFrameCommander()
        frame.update(snapshot("/rooms/main"))
        let date = "2026-11-27T10:00:00.000Z"
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "buildCodeName": "acme/shop",
            "messages": [[
                "id": "preview-request", "authorKind": "human", "authorName": "Ada",
                "text": WalyDevelopment.preparationPrompt, "createdAt": date,
            ]],
            "stars": [[
                "id": "prep-star", "sourceMessageId": "preview-request", "title": "Prepare the website",
                "status": "needs_you", "createdAt": date,
                "build": ["approval": ["id": "approval-1", "summary": "Install project dependencies"]],
            ]],
        ])))
        let model = frame.workspace(for: "p1")
        model.receive(DropClassifier.classify(text: "https://github.com/acme/shop"))
        model.sentApprovalID = "approval-1"
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        WalyDevelopment.settleTimeout = .milliseconds(300)
        defer { WalyDevelopment.settleTimeout = .seconds(240) }
        await WalyDevelopment.open(frame: frame, model: model, waly: waly, session: waly.session) { _ in
            Issue.record("The preview started before the Build approval.")
            return nil
        }
        #expect(model.sentApprovalID == nil)
        #expect(model.approvalError == "The connected Mac didn’t apply your decision. Try again.")
        #expect(model.developmentSetup == .awaitingBuild)
        #expect(waly.state == .needsYou)
    }

    @Test func aRunningLocalSiteIsStillThePreviewAfterTheAppRestarts() async throws {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(snapshot("/rooms/main"))
        let date = "2026-11-27T10:00:00.000Z"
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "buildCodeName": "acme/shop",
            "messages": [[
                "id": "preview-request", "authorKind": "human", "authorName": "Ada",
                "text": WalyDevelopment.preparationPrompt, "createdAt": date,
            ]],
            "stars": [[
                "id": "prep-star", "sourceMessageId": "preview-request", "title": "Prepare the website",
                "status": "done", "createdAt": date, "build": ["step": "Completed"],
            ]],
        ])))
        let model = frame.workspace(for: "p1")
        // A new app session: Browser shows the project's running site, but nothing remembers who started it.
        model.request(.browser)
        model.browserPageURL = URL(string: "http://127.0.0.1:3000/pricing?utm=1")
        #expect(model.developmentPreview == nil)
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        // No circle was captured: the spoken edit alone is enough while the site is on screen.
        await WorkspaceScreen.sendToWaly("Make the button blue", frame: frame, waly: waly, session: waly.session,
                                         model: model, circles: [], extraAttachmentIDs: [])
        let call = try #require(commander.calls.last)
        #expect(call.arguments["build"] as? Bool == true)
        #expect(call.arguments["starTaskId"] as? String == "prep-star")
        #expect((call.arguments["body"] as? String)?.contains("Make the button blue") == true)
        #expect((call.arguments["body"] as? String)?.contains("/pricing") == true)

        model.loadedBrowserPageURL = model.browserPageURL
        await WalyDevelopment.showSiteOnCanvas(frame: frame, model: model, waly: waly, session: waly.session,
                                              checkLoadedSite: { _ in false })
        #expect(model.developmentSetup == .siteNotRunning)
        #expect(!model.panes.tools.contains(.canvas))
        await WalyDevelopment.showSiteOnCanvas(frame: frame, model: model, waly: waly, session: waly.session,
                                              checkLoadedSite: { _ in true })
        #expect(model.panes.tools.contains(.canvas))
        #expect(frame.canvasPreviews.map(\.url) == [URL(string: "http://127.0.0.1:3000/")!])
        #expect(frame.canvasPreviewFocus?.starID == "prep-star")
    }

    @Test func aPageThatIsNotTheLocalSiteIsNeverTreatedAsAnEdit() async throws {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(snapshot("/rooms/main"))
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "buildCodeName": "acme/shop",
        ])))
        let model = frame.workspace(for: "p1")
        model.request(.browser)
        model.browserPageURL = URL(string: "https://github.com/acme/shop")
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        await WorkspaceScreen.sendToWaly("Make the button blue", frame: frame, waly: waly, session: waly.session,
                                         model: model, circles: [], extraAttachmentIDs: [])
        #expect(commander.calls.last?.arguments["build"] as? Bool != true)
    }

    @Test func walyWebsiteEditStartsBuildAndKeepsStagedChatFiles() async throws {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(snapshot("/rooms/main"))
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "buildCodeName": "Test site",
        ])))
        let model = frame.workspace(for: "p1")
        model.pendingAttachmentIDs = ["draft-file"]
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        await WorkspaceScreen.sendToWaly("Edit the website. Make this blue.", frame: frame, waly: waly,
                                         session: waly.session, model: model,
                                         circles: [WalyCircle(tool: .browser, detail: "button “Sign up”")],
                                         extraAttachmentIDs: [])
        let call = try #require(commander.calls.last)
        #expect(call.arguments["build"] as? Bool == true)
        #expect(call.arguments["body"] as? String == "Make this blue.\n\nWorkspace: Circled: Browser button “Sign up”.")
        #expect((call.arguments["attachmentIds"] as? [String])?.isEmpty == true)
        #expect(model.pendingAttachmentIDs == ["draft-file"])
        #expect(waly.state == .working)
    }

    @Test func walyWebsiteEditWithoutACircleNamesWhatThePointerWasOn() async throws {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(snapshot("/rooms/main"))
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "buildCodeName": "Test site",
        ])))
        let model = frame.workspace(for: "p1")
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        await WorkspaceScreen.sendToWaly("Edit the website. Make this blue.", frame: frame, waly: waly,
                                         session: waly.session, model: model, circles: [],
                                         pointedAt: WalyCircle(tool: .browser, detail: "button “Sign up”"),
                                         extraAttachmentIDs: [])
        let call = try #require(commander.calls.last)
        #expect(call.arguments["build"] as? Bool == true)
        #expect(call.arguments["body"] as? String == "Make this blue.\n\nWorkspace: Pointer on: Browser button “Sign up”.")
    }

    @Test func mainChatRoutesWithOrWithoutStarCandidates() async {
        let model = FrameModel()
        let commander = FakeFrameCommander()
        model.commander = commander
        model.update(snapshot("/rooms/main"))
        #expect(await model.routeStream("Please revise it", provider: "codex") == .new)
        #expect(commander.routeCalls.isEmpty)

        model.updateStream(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "stars": [],
        ])!)
        #expect(await model.routeStream("Add a login page", provider: "codex") == .new)
        #expect(commander.routeCalls.count == 1)
        #expect((commander.routeCalls.first?.arguments["stars"] as? [[String: String]]) == [])

        model.updateStream(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "stars": [["id": "10000000-0000-4000-8000-000000000001", "sourceMessageId": "m1",
                       "title": "Profile", "status": "done", "createdAt": "2026-11-14T10:00:00.000Z"]],
        ])!)
        commander.routeResult = .ask(id: "10000000-0000-4000-8000-000000000001", title: "Profile")
        #expect(await model.routeStream("Please revise it", provider: "codex") == commander.routeResult)
        #expect(commander.routeCalls.count == 2)
        #expect(commander.routeCalls.last?.arguments["body"] as? String == "Please revise it")
        #expect(commander.routeCalls.last?.arguments["providerOverride"] as? String == "codex")
    }

    @Test func openingAScreenFromTheChatOpensCanvasFocusedOnIt() {
        let model = FrameModel()
        model.update(snapshot("/rooms/main"))
        model.openScreenInCanvas("s1")
        #expect(model.projectPanel == .canvas)
        #expect(model.canvasScreenID == "s1")
        #expect(model.canvasStarID == nil)
        model.showProjectCanvas()
        #expect(model.canvasScreenID == nil)
        model.openScreenInCanvas("s2")
        model.togglePanel(.canvas)
        #expect(model.projectPanel == nil)
        #expect(model.canvasScreenID == nil)
    }
    private let ws = "ws"
    private let tabs = [
        FrameTab(id: "main", projectID: "p1", name: "Main", createdAt: "1"),
        FrameTab(id: "design", projectID: "p1", name: "Design pass", createdAt: "2"),
        FrameTab(id: "other", projectID: "p2", name: "Main", createdAt: "1"),
    ]
    private let projects = [
        FrameProject(id: "p1", name: "Orion", icon: "rocket", color: "teal"),
        FrameProject(id: "p2", name: "Hermord", icon: "folder", color: "blue"),
    ]

    private func snapshot(_ suffix: String) -> FrameSnapshot {
        FrameSnapshot(workspaceID: ws, path: "/\(ws)\(suffix)", projects: projects, tabs: tabs, hasTasteUpdates: false)
    }

    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
    }

    @Test func showsTheOpenProjectAndItsTabs() {
        let model = FrameModel()
        #expect(!model.isAvailable)
        model.update(snapshot("/rooms/design"))
        #expect(model.isAvailable)
        #expect(model.currentProject?.name == "Orion")
        #expect(model.currentTabs.map(\.id) == ["main", "design"])
        #expect(model.tabSelection == "design")
        #expect(model.chatCount(for: projects[0]) == 2)
    }

    @Test func switchingBackToAProjectOpensMainChat() async {
        let model = FrameModel()
        let commander = FakeFrameCommander()
        model.commander = commander
        model.update(snapshot("/rooms/design"))
        model.update(snapshot("/rooms/other"))

        model.sidebarSelection = .project("p1")
        #expect(model.destination == .project("p1"))
        await settle()
        #expect(commander.navigatedPaths() == ["/ws/rooms/main"])
    }

    @Test func canvasGivesSpaceBackToTheChatWhenClosed() {
        let model = FrameModel()
        model.update(snapshot("/rooms/main"))
        #expect(model.isSidebarOpen)
        model.togglePanel(.canvas)
        #expect(model.projectPanel == .canvas)
        #expect(!model.isSidebarOpen)
        model.togglePanel(.canvas)
        #expect(model.projectPanel == nil)
        #expect(model.isSidebarOpen)
    }

    @Test func workspaceFillsWindowWithoutChangingTheSidebarPreference() {
        let model = FrameModel()
        model.update(snapshot("/rooms/main"))
        #expect(model.showsWorkspace)
        #expect(!model.showsSidebar)
        model.toggleSidebar()
        #expect(model.isSidebarOpen)

        model.open(.home)
        #expect(!model.showsWorkspace)
        #expect(model.showsSidebar)
    }

    @Test func workspaceCanvasRoutesOnlyTheSelectedProjectWithoutChangingClassicPanels() async {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: NativeCanvas.defaultsKey)
        func restore(_ value: Any?) {
            if let value {
                defaults.set(value, forKey: NativeCanvas.defaultsKey)
            } else {
                defaults.removeObject(forKey: NativeCanvas.defaultsKey)
            }
        }
        let model = FrameModel()
        let commander = FakeFrameCommander()
        model.commander = commander
        model.update(snapshot("/rooms/main"))
        // The new Canvas stays on the conversation. Put the key back before yielding
        // so a test of the web drawing path is not left looking at this value. No
        // restore after the awaits: by then `previous` may be another test's value.
        defaults.set(true, forKey: NativeCanvas.defaultsKey)
        model.setWorkspaceCanvas(true)
        restore(previous)
        await settle()
        #expect(commander.navigatedPaths() == ["/ws/rooms/main?tab=conversation"])
        #expect(model.projectPanel == nil)
        #expect(model.isSidebarOpen)

        model.open(.project("p2"))
        model.setWorkspaceCanvas(false)
        await settle()
        #expect(commander.navigatedPaths().last == "/ws/rooms/other")
        #expect(commander.navigatedPaths().count == 2)

        model.update(snapshot("/rooms/other"))
        model.setWorkspaceCanvas(false)
        await settle()
        #expect(commander.navigatedPaths().last == "/ws/rooms/other?tab=conversation")
    }

    @Test func returningToClassicFromWorkspaceCanvasRestoresTheConversationRoute() async {
        let model = FrameModel()
        let commander = FakeFrameCommander()
        let projectID = UUID().uuidString
        model.commander = commander
        model.update(FrameSnapshot(
            workspaceID: ws,
            path: "/\(ws)/rooms/main?tab=user-flows",
            projects: [FrameProject(id: projectID, name: "Orion", icon: "rocket", color: "teal")],
            tabs: [FrameTab(id: "main", projectID: projectID, name: "Main", createdAt: "1")],
            hasTasteUpdates: false
        ))
        model.workspace(for: projectID).request(.canvas)
        defer { model.isClassicProjectView = false }

        model.isClassicProjectView = true
        await settle()
        #expect(model.projectPanel == nil)
        #expect(commander.navigatedPaths() == ["/ws/rooms/main?tab=conversation"])
    }

    @Test func canvasOpenedFromAStarKeepsThatConversationUntilReturnOrClose() {
        let model = FrameModel()
        model.update(snapshot("/rooms/main"))
        model.updateStream(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "stars": [["id": "t1", "sourceMessageId": "m1", "title": "Review",
                       "status": "working", "createdAt": "2026-11-14T10:00:00.000Z"]],
        ])!)
        model.openStar("t1")
        model.togglePanel(.canvas)
        #expect(model.projectPanel == .canvas)
        #expect(model.canvasStarID == "t1")
        #expect(model.openStarID == nil)
        model.isCanvasExpanded = true
        #expect(model.canvasStarID == "t1")
        model.showProjectCanvas()
        #expect(model.canvasStarID == nil)
        #expect(model.projectPanel == .canvas)
        model.openStar("t1")
        #expect(model.canvasStarID == "t1")
        #expect(model.projectPanel == .canvas)
        model.togglePanel(.canvas)
        #expect(model.canvasStarID == nil)
        #expect(!model.isCanvasExpanded)
    }

    @Test func canvasFromTheProjectStartsWholeAndClearsFocusOnProjectSwitch() {
        let model = FrameModel()
        model.update(snapshot("/rooms/main"))
        model.togglePanel(.canvas)
        #expect(model.canvasStarID == nil)
        model.update(snapshot("/rooms/other"))
        #expect(model.canvasStarID == nil)
        model.update(snapshot("/rooms/main"))
        #expect(model.projectPanel == .canvas)
        #expect(model.canvasStarID == nil)
    }

    @Test func eachProjectRemembersItsPanel() {
        let model = FrameModel()
        model.update(snapshot("/rooms/main"))
        model.togglePanel(.todo)
        model.update(snapshot("/rooms/other"))
        #expect(model.projectPanel == nil)
        model.update(snapshot("/rooms/main"))
        #expect(model.projectPanel == .todo)
    }

    @Test func openingAnEarlierChatLeavesAStarDetail() {
        let model = FrameModel()
        model.update(snapshot("/rooms/main"))
        let fields: [String: Any] = [
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "stars": [["id": "t1", "sourceMessageId": "m1", "title": "Review",
                       "status": "working", "createdAt": "2026-11-14T10:00:00.000Z"]],
        ]
        model.updateStream(StreamSnapshot.decode(fields)!)
        model.openStar("t1")
        #expect(model.projectPanel == .star)
        model.update(snapshot("/rooms/design"))
        #expect(model.projectPanel == .todo)
        #expect(model.openStarID == nil)
    }

    @Test func toolbarConstellationsIconWhileAStarIsOpenReturnsToConstellations() {
        let model = FrameModel()
        model.update(snapshot("/rooms/main"))
        model.updateStream(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "stars": [["id": "t1", "sourceMessageId": "m1", "title": "Review",
                       "status": "working", "createdAt": "2026-11-14T10:00:00.000Z"]],
        ])!)
        model.openStar("t1")
        #expect(model.projectPanel == .star)

        model.togglePanel(.todo)
        #expect(model.projectPanel == .todo)
        #expect(model.openStarID == nil)

        // Switching away and back keeps the list, not the old Star.
        model.update(snapshot("/rooms/other"))
        model.update(snapshot("/rooms/main"))
        #expect(model.projectPanel == .todo)
        #expect(model.openStarID == nil)
    }

    @Test func panelCloseButtonOnAStarClosesThePanel() {
        let model = FrameModel()
        model.update(snapshot("/rooms/main"))
        model.updateStream(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "stars": [["id": "t1", "sourceMessageId": "m1", "title": "Review",
                       "status": "working", "createdAt": "2026-11-14T10:00:00.000Z"]],
        ])!)
        model.openStar("t1")
        // The header ✕ toggles whatever panel is open.
        model.togglePanel(.star)
        #expect(model.projectPanel == nil)
        #expect(model.openStarID == nil)
    }

    @Test func returningToAProjectRestoresItsStar() {
        let model = FrameModel()
        model.update(snapshot("/rooms/main"))
        model.updateStream(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "stars": [["id": "t1", "sourceMessageId": "m1", "title": "Review",
                       "status": "working", "createdAt": "2026-11-14T10:00:00.000Z"]],
        ])!)
        model.openStar("t1")
        model.update(snapshot("/rooms/other"))
        model.update(snapshot("/rooms/main"))
        #expect(model.projectPanel == .star)
        #expect(model.openStarID == "t1")
    }

    @Test func aProjectNeverVisitedOpensItsFirstChat() async {
        let model = FrameModel()
        let commander = FakeFrameCommander()
        model.commander = commander
        model.update(snapshot(""))
        model.sidebarSelection = .project("p2")
        await settle()
        #expect(commander.navigatedPaths() == ["/ws/rooms/other"])
    }

    @Test func aProjectWithNoChatsLoadsItsAddressAsAFullPage() async {
        let model = FrameModel()
        let commander = FakeFrameCommander()
        model.commander = commander
        model.update(FrameSnapshot(workspaceID: ws, path: "/ws", projects: projects, tabs: [], hasTasteUpdates: false))
        model.sidebarSelection = .project("p2")
        await settle()
        #expect(commander.navigatedPaths().isEmpty)
        #expect(commander.loads == ["/ws/projects/p2"])
    }

    @Test func loadsThePageWhenNoPageAnswers() async {
        let model = FrameModel()
        let commander = FakeFrameCommander()
        commander.navigateResult = .unavailable
        model.commander = commander
        model.update(snapshot(""))
        model.sidebarSelection = .taste
        await settle()
        #expect(commander.loads == ["/ws/inspiration?tab=taste"])
    }

    @Test func failuresBecomeAnAlert() async {
        let model = FrameModel()
        let commander = FakeFrameCommander()
        commander.result = .failed("We could not delete the project.")
        model.commander = commander
        model.update(snapshot(""))
        await model.delete(projects[0])
        #expect(model.isShowingError)
        #expect(model.errorMessage == "We could not delete the project.")
        #expect(await model.createProject(name: "X", color: "red") == nil)
    }

    @Test func createProjectReturnsTheNewProjectID() async {
        let model = FrameModel()
        let commander = FakeFrameCommander()
        commander.result = .ok(path: "/ws/projects/9F1C2D3E-0000-4000-8000-000000000001")
        model.commander = commander
        model.update(snapshot(""))
        #expect(await model.createProject(name: "Acme", color: "blue") == "9F1C2D3E-0000-4000-8000-000000000001")
    }

    @Test func sidebarHighlightStaysOnTheClickedPlaceUntilThePageArrives() async {
        let model = FrameModel()
        let commander = FakeFrameCommander()
        model.commander = commander
        model.update(snapshot(""))
        #expect(model.destination == .home)

        model.sidebarSelection = .taste
        #expect(model.destination == .taste)

        // An intermediate snapshot can still report the old route (activity poll,
        // mid-navigation). The highlight must not snap back.
        model.update(snapshot(""))
        #expect(model.destination == .taste)

        model.update(snapshot("/inspiration?tab=taste"))
        #expect(model.destination == .taste)
        #expect(model.pendingDestination == nil)
    }

    @Test func signingOutHidesTheSidebar() {
        let model = FrameModel()
        model.update(snapshot(""))
        model.pageDidLeaveFrame()
        #expect(!model.isAvailable)
        #expect(model.destination == nil)
    }

    @Test func toggleSidebarFlipsOnlyWhileSignedIn() {
        let model = FrameModel()
        #expect(model.isSidebarOpen)
        model.toggleSidebar()
        #expect(model.isSidebarOpen) // ignored while signed out
        model.update(snapshot(""))
        model.toggleSidebar()
        #expect(!model.isSidebarOpen)
        model.toggleSidebar()
        #expect(model.isSidebarOpen)
    }
}
