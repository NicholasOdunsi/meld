import OrionAppCore
import Testing
import WebKit
@testable import Orion

@MainActor
struct BloomTests {
    @Test func expressionsCoverTheStateMachine() {
        let expected: [WalyState: Bloom.Expression] = [
            .resting: .idle, .summoned: .idle, .listening: .listening, .pointing: .pointing,
            .thinking: .thinking, .working: .working, .needsYou: .asking, .didntCatch: .error, .done: .done,
        ]
        for state in WalyState.allCases {
            #expect(Bloom.Expression(state) == expected[state])
        }
        #expect(Set(expected.values) == Set(Bloom.Expression.allCases))
    }

    @Test func planningBetweenStepsAndRecoverableFailures() {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        waly.apply(.working)
        waly.beginPlanning(session: waly.session, request: "Change the label")
        #expect(waly.expression == .thinking)
        waly.endPlanning(session: waly.session)
        #expect(waly.expression == .working)
        waly.apply(.needsYou)
        #expect(waly.expression == .asking)
        waly.apply(.working)
        waly.showFailure()
        #expect(waly.state == .needsYou)
        #expect(waly.expression == .error)
        waly.apply(.working)
        waly.apply(.done)
        #expect(waly.expression == .done)
    }

    @Test func resultFailureSurvivesTimeoutButNotANewSummon() {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        waly.finishRequest(session: waly.session, result: .init(text: "Couldn’t edit", focus: .none),
                           allowDone: true, failed: true)
        #expect(waly.expression == .error)
        waly.apply(.timeout)
        #expect(waly.expression == .error)
        waly.apply(.tap)
        waly.apply(.ready)
        #expect(waly.expression == .listening)
    }

    @Test func screenSelectionScalesWithItsFlowCard() throws {
        let data = Data(#"{"x":20,"y":60,"width":80,"height":40}"#.utf8)
        let selection = try JSONDecoder().decode(ScreenCircle.Element.Bounds.self, from: data)
        let box = CGRect(x: 12, y: 30, width: 200, height: 150)
        let viewport = CGSize(width: 400, height: 600)
        let region = WalyTarget.region(selection, in: box, viewport: viewport)
        #expect(region == CGRect(x: 22, y: 45, width: 40, height: 10))
        #expect(WalyTarget.region(nil, in: box, viewport: viewport) == box)
    }

    @Test func liveTargetFollowsReflowAndZoom() async throws {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        _ = try await view.evaluateJavaScript("""
            document.body.innerHTML = '<button style="position:absolute;left:20px;top:40px;width:100px;height:40px">Save</button>'
            """)
        let id = UUID().uuidString
        CanvasCirclePages.update(view, elementID: id, taskID: nil, closesStarPreview: false,
                                 frame: CGRect(x: 10, y: 20, width: 200, height: 150),
                                 cssZoom: 0.5, snapshotScale: 1, active: true)
        defer { CanvasCirclePages.remove(view) }
        let target = WalyTarget.page(id: id, path: [0])
        let pane = CGRect(x: 100, y: 50, width: 400, height: 300)
        let first = await target.pageRect(pane: pane)
        #expect(first == CGRect(x: 120, y: 90, width: 50, height: 20))
        _ = try await view.evaluateJavaScript("document.body.firstElementChild.style.left = '60px'")
        let moved = await target.pageRect(pane: pane)
        #expect(moved == first?.offsetBy(dx: 20, dy: 0))
        _ = try await view.evaluateJavaScript("document.body.firstElementChild.style.left = '600px'")
        #expect(await target.pageRect(pane: pane) == nil)
        _ = try await view.evaluateJavaScript("document.body.innerHTML = ''")
        #expect(await target.pageRect(pane: pane) == nil)
    }

    @Test func backgroundFailureDuringListeningDoesNotPoisonNextRequest() {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.ready)
        waly.finishRequest(session: waly.session - 1, result: .init(text: "Failed", focus: .none),
                           allowDone: false, failed: true)
        #expect(waly.resultIsShowing)
        #expect(waly.expression == .listening)
        waly.apply(.tap)
        #expect(waly.expression == .thinking)
    }

    @Test(arguments: [true, false])
    func lastAttemptControlsTheResult(succeeded: Bool) {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        let steps = [WalyStepRecord(tool: "edit_element", ok: false, detail: "Failed"),
                     WalyStepRecord(tool: "edit_element", ok: succeeded, detail: "Retry")]
        WalyAgent.report(steps, session: waly.session, model: WorkspaceModel(), waly: waly)
        #expect(waly.resultIsShowing)
        #expect(waly.expression == (succeeded ? .done : .error))
    }

    @Test func anAnswerBesideWorkStaysOnTheResult() {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        var spoken: [String] = []
        waly.speaker = { spoken.append($0) }
        let steps = [
            WalyStepRecord(tool: "edit_screen", ok: true, detail: "Updated Home: it dark",
                           name: "Home", gist: "it dark", focus: .screen("home")),
            WalyStepRecord(tool: "say", ok: true, detail: "We launch on 14 February."),
        ]
        waly.say(.init(text: "We launch on 14 February.", style: .bubble))
        WalyAgent.report(steps, session: waly.session, model: WorkspaceModel(), waly: waly)
        #expect(waly.resultIsShowing)
        #expect(waly.reply?.text.contains("We launch on 14 February.") == true)
        #expect(waly.reply?.text.contains("Updated Home") == true)
        #expect(spoken.last?.contains("We launch on 14 February.") == true)
        #expect(spoken.last?.contains("Updated Home") == true)
    }

    @Test func cancelDuringReplanningClearsTargetAndPose() {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        let job = waly.session
        waly.apply(.tap)
        waly.apply(.tap)
        waly.target = .page(id: "preview", path: [1])
        waly.apply(.working)
        waly.apply(.needsYou)
        #expect(waly.trackedTarget != nil)
        waly.beginPlanning(session: job, request: "Try again")
        #expect(waly.expression == .thinking)
        waly.cancel()
        waly.endPlanning(session: job)
        #expect(waly.expression == .idle)
        #expect(waly.target == nil)
        #expect(waly.trackedTarget == nil)
    }

    @Test func openCanvasWithNoFreePaneGetsStuck() async {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        let model = WorkspaceModel()
        // Simulate a full layout without Canvas while only three tools are enabled.
        model.panes = WorkspacePanes(tools: Array(repeating: .docs, count: PaneLayout.maxPanes))
        await WorkspaceScreen.sendToWaly("Open canvas", frame: FrameModel(), waly: waly, session: waly.session,
                                         model: model, circles: [], extraAttachmentIDs: [])
        #expect(waly.reply?.text == "Close a pane first")
        #expect(waly.state == .didntCatch)
        #expect(waly.expression == .error)
    }

    @Test func actionsPrioritizeErrorsThenQuestionsThenSuccess() {
        let model = WorkspaceModel()
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        let size = CGSize(width: 800, height: 500)
        let layer = WalyActionLayer(model: model, frame: FrameModel(), waly: waly, bounds: size,
                                    placement: WalyPlacement(target: nil, tracking: false, fallback: .zero, bounds: size))
        model.developmentSetup = .ready
        #expect(layer.expression == .asking)
        #expect(layer.pausesFace)
        waly.apply(.tap)
        waly.apply(.tap)
        waly.apply(.working)
        #expect(layer.expression == .working)
        model.developmentSetup = .explained("Ready")
        #expect(layer.expression == .done)
        model.walyQuestion = .init(message: "Which?", button: "This", accept: { _ in }, answer: { _ in })
        #expect(layer.expression == .asking)
        #expect(!layer.pausesFace)
        model.approvalError = "Try again"
        #expect(layer.expression == .error)
        model.approvalError = nil
        model.developmentSetup = .failed("Failed")
        #expect(layer.expression == .error)
    }

    @Test func staticPosesUseExpressiveKeyframes() {
        func peak(_ expression: Bloom.Expression) -> Bloom.Pose {
            Bloom.Pose(expression, time: expression.peakTime)
        }
        #expect(peak(.idle).x < 0)
        #expect(peak(.listening).left > 1.4)
        #expect(peak(.thinking).purse > 2)
        #expect(peak(.working).gaze > 5)
        #expect(peak(.pointing).right < 0.3)
        #expect(peak(.done).flush > 0.8)
        #expect(peak(.asking).tilt == -9)
        #expect(peak(.error).lift > 2)
    }

    @Test func rightEdgeBubblesAvoidTheEntireTargetAtDifferentSizes() {
        let bounds = CGSize(width: 800, height: 500)
        for rect in [CGRect(x: 650, y: 10, width: 145, height: 40),
                     CGRect(x: 100, y: 10, width: 690, height: 50),
                     CGRect(x: 50, y: 400, width: 745, height: 90)] {
            let placement = WalyPlacement(target: rect, tracking: true, fallback: .zero, bounds: bounds)
            for size in [CGSize(width: 260, height: 48), CGSize(width: 320, height: 140)] {
                let bubble = CGRect(origin: placement.bubbleOrigin(size: size, in: bounds), size: size)
                #expect(CGRect(origin: .zero, size: bounds).contains(bubble))
                #expect(!rect.intersects(bubble))
                #expect(!CGRect(origin: placement.origin, size: CGSize(width: 40, height: 40)).intersects(bubble))
            }
        }
    }

    @Test func screenTracksTheCircledCopyAcrossCameraChangesAndRemoval() async throws {
        let ids = BoardIDs.counting(now: 1)
        let first = BoardFactory.screenFrame(screenID: "ds-login", rect: CGRect(x: 10, y: 20, width: 100, height: 80), ids: ids)
        let second = BoardFactory.screenFrame(screenID: "ds-login", rect: CGRect(x: 200, y: 20, width: 100, height: 80), ids: ids)
        let source = FakeBoardSource()
        source.readResult = .ok(revision: 1, document: BoardDocument(elements: [first, second]))
        let store = BoardStore(roomID: "main", source: source)
        await store.open()
        let stream = try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
        ]))
        let scene = CGRect(x: 25, y: 30, width: 15, height: 15)
        let hit = try #require(WalyCapture.screenBox(id: "login", store: store, stream: stream, intersecting: scene))
        #expect(hit.elementID == first.id)
        var circle = WalyCircle(tool: .canvas, detail: nil, screenID: "login")
        circle.boardElementIDs["login"] = hit.elementID
        let target = WalyTarget.screen(id: "login", circle: circle)
        let pane = CGRect(x: 40, y: 80, width: 800, height: 500)
        func rect() -> CGRect? { target.screenRect(store: store, stream: stream, pane: pane) }
        #expect(rect() == CGRect(x: 50, y: 100, width: 100, height: 80))
        store.camera = BoardCamera(scrollX: 5, scrollY: 10, zoom: 2)
        #expect(rect() == CGRect(x: 70, y: 140, width: 200, height: 160))
        store.camera = BoardCamera(scrollX: -150)
        #expect(rect() == nil)
        store.camera = BoardCamera()
        store.edit { $0.removeFirst() }
        #expect(rect() == nil)
        let parked = WalyPlacement(target: rect(), tracking: true, fallback: CGPoint(x: 700, y: 400), bounds: pane.size)
        #expect(parked.origin == .zero)
    }

    @Test func moveRebasesDestinationAndFollowsTheMovedNode() {
        func mark(_ path: [Int]) -> WalyElementEditor.Mark {
            .init(thing: CircledThing(kind: .pageElement(path: path, src: nil), description: "button"),
                  taskID: "task", live: false, pageID: "page")
        }
        let source = mark([0, 1])
        #expect(WalyElementEditor.movedTarget(from: source, to: mark([0, 4]), position: .before)
                == .page(id: "page", path: [0, 3]))
        #expect(WalyElementEditor.movedTarget(from: source, to: mark([0, 4]), position: .after)
                == .page(id: "page", path: [0, 4]))
        #expect(WalyElementEditor.movedTarget(from: source, to: mark([0, 4, 2]), position: .insideStart)
                == .page(id: "page", path: [0, 3, 2, 0]))
        #expect(WalyElementEditor.movedTarget(from: source, to: mark([0, 0]), position: .insideEnd)
                == .page(id: "page", path: [0, 0], lastChild: true))
        #expect(WalyElementEditor.movedTarget(from: source, to: mark([1, 1]), position: .after)
                == .page(id: "page", path: [1, 2]))
    }
}
