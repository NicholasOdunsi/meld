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
