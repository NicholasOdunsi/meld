import CoreGraphics
import Foundation
import Testing
@testable import Orion
@testable import OrionAppCore

@MainActor
struct NativeWalyDrawingTests {
    @Test func placingTheSameTaskTwiceAddsItOnceAndFitsTheCamera() async throws {
        // The store holds its source weakly, so the test has to keep this fake alive.
        let source = FakeBoardSource()
        let store = BoardStore(roomID: "main", source: source, ids: .counting(now: 1), clock: { 100 })
        await store.open()
        store.viewSize = CGSize(width: 800, height: 600)
        let drawing = WalyDrawingSpec(
            title: "Go",
            nodes: [.init(id: "form", label: "A", shape: "box", column: 0, row: 0)],
            edges: [])

        #expect(WalyDrawing.place(drawing, taskID: "new", on: store))
        let title = try #require(store.elements.first { $0.id == "waly-new:title" })
        #expect(title.x == 400 && title.y == 300)
        let bounds = try #require(BoardGeometry.bounds(of: store.elements))
        #expect(store.camera == BoardCamera.fitting(bounds, in: store.viewSize, maxZoom: 1))
        let count = store.elements.count
        store.camera = BoardCamera(scrollX: 3, scrollY: 4, zoom: 2)
        #expect(WalyDrawing.place(drawing, taskID: "new", on: store))
        #expect(store.elements.count == count)
        #expect(store.camera == BoardCamera(scrollX: 3, scrollY: 4, zoom: 2))
        #expect(store.history.canUndo)
        store.undo()
        #expect(store.elements.isEmpty)
        _ = source.readResult
    }

    @Test func aFailedDrawingSaysWhatTheWebPathSays() async throws {
        let (frame, commander) = try openedFrame()
        commander.drawingReplies = [.queued("drawing-task")]
        commander.stringReplies = [#"{"status":"error","message":"Waly couldn’t finish the drawing. Try again."}"#]
        let model = frame.workspace(for: "p1")
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        await WalyDrawing.draw("Sketch the sign-up flow", roomID: "main", frame: frame, model: model,
                               waly: waly, session: waly.session, native: true)
        #expect(commander.stringCalls.count == 1)
        #expect(commander.stringCalls.first?.arguments["taskId"] as? String == "drawing-task")
        #expect(waly.reply?.text == "Waly couldn’t finish the drawing. Try again.")
        #expect(waly.state == .needsYou)
    }

    @Test func noAnswerFromThePageMeansKeepWaiting() async throws {
        let (frame, commander) = try openedFrame()
        // The page answered nothing: it may be reloading. The web path keeps polling then too.
        #expect(await frame.walyDrawingResult(roomID: "main", taskID: "t") == .pending)
        #expect(await frame.walyDrawingResult(roomID: "other", taskID: "t") == .pending)
        commander.stringReplies = [#"{"status":"error"}"#]
        #expect(await frame.walyDrawingResult(roomID: "main", taskID: "t") == .failed)
    }

    private func openedFrame() throws -> (FrameModel, FakeFrameCommander) {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(FrameSnapshot(workspaceID: "ws", path: "/ws/rooms/main",
                                   projects: [FrameProject(id: "p1", name: "Orion", icon: "rocket", color: "teal")],
                                   tabs: [FrameTab(id: "main", projectID: "p1", name: "Main", createdAt: "1")],
                                   hasTasteUpdates: false))
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
        ])))
        return (frame, commander)
    }

    @Test func aBoardThatIsNotReadyOrNotOnScreenIsLeftUntouched() async {
        // The store holds its source weakly, so the test has to keep this fake alive.
        let source = FakeBoardSource()
        let store = BoardStore(roomID: "main", source: source, ids: .counting(now: 1), clock: { 100 })
        let drawing = WalyDrawingSpec(
            title: "Go",
            nodes: [.init(id: "form", label: "A", shape: "box", column: 0, row: 0)],
            edges: [])
        #expect(!WalyDrawing.place(drawing, taskID: "new", on: store))
        await store.open()
        #expect(!WalyDrawing.place(drawing, taskID: "new", on: store))
        #expect(store.elements.isEmpty)
        _ = source.readResult
    }
}
