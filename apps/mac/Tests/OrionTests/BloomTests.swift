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

    @Test func faceStaysAtTheTargetWhenSpeechMovesToTheLeft() {
        let size = CGSize(width: 800, height: 500)
        let point = WalyFigure.origin(at: CGPoint(x: 795, y: 10), in: size)
        #expect(point == CGPoint(x: 760, y: 0))
        #expect(WalyFigure.bubbleX(from: point, width: 260, in: size) + 260 < point.x)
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
        let frame = FrameModel()
        let first = await target.rect(in: frame, pane: pane)
        #expect(first == CGRect(x: 120, y: 90, width: 50, height: 20))
        _ = try await view.evaluateJavaScript("document.body.firstElementChild.style.left = '60px'")
        let moved = await target.rect(in: frame, pane: pane)
        #expect(moved == first?.offsetBy(dx: 20, dy: 0))
    }
}
