import CoreGraphics
import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct PasteCodeTests {
    @Test func startsAsAPhoneNamedPastedScreen() {
        let model = PasteCodeModel()
        #expect(model.name == "Pasted screen")
        #expect(model.code.isEmpty)
        #expect(!model.canAdd)
        #expect(model.message == nil)
        #expect(model.formFactor == .phone)
        #expect(PasteFormFactor.allCases.map(\.title) == ["Phone", "Tablet", "Desktop"])
        #expect(PasteFormFactor.allCases.map(\.rawValue) == ["phone", "tablet", "desktop"])
    }

    @Test func placesTheScreenToTheRightAndWakesIt() async throws {
        // BoardStore holds its source weakly. This local has to live for the whole test.
        let source = FakeBoardSource()
        defer { withExtendedLifetime(source) {} }
        let store = await openedBoard(source)
        store.tool = .pen
        store.edit { elements in
            elements.append(box("right", x: 200, y: 50, width: 10, height: 80))
            elements.append(box("top", x: 10, y: 10, width: 40, height: 20))
        }
        let engine = Engine()
        engine.result = .created(boardScreenID: "ds-landing", width: 834, height: 1112)
        let model = PasteCodeModel()
        let code = "export function Hi() { return <p>Hi</p> }"
        model.name = "Landing"
        model.code = code
        model.formFactor = .tablet

        var seen: (id: String, selection: Set<String>, camera: BoardCamera, tool: BoardTool)?
        let added = await model.add(engine: engine, store: store) { id in
            seen = (id, store.selection, store.camera, store.tool)
        }

        let frames = store.elements.filter { $0.kind == .embeddable }
        let frame = try #require(frames.first)
        let fitted = BoardCamera.fitting(BoardGeometry.bounds(of: frame), in: store.viewSize, maxZoom: 1)
        #expect(added)
        #expect(frames.count == 1)
        #expect(frame.x == 290)
        #expect(frame.y == 10)
        #expect(frame.width == 834)
        #expect(frame.height == 1112)
        #expect(frame.link == "orion-screen://ds-landing")
        #expect(store.elements.map(\.id).contains("right"))
        #expect(store.elements.map(\.id).contains("top"))
        #expect(store.selection == [frame.id])
        #expect(store.camera == fitted)
        #expect(store.tool == .select)
        #expect(seen?.id == frame.id)
        #expect(seen?.selection == [frame.id])
        #expect(seen?.camera == fitted)
        #expect(seen?.tool == .select)
        #expect(model.message == nil)
        #expect(engine.calls == [Engine.Call(roomID: "room-1", name: "Landing", code: code, formFactor: "tablet")])
    }

    @Test func emptyBoardStartsAtTheOrigin() async throws {
        let source = FakeBoardSource()
        defer { withExtendedLifetime(source) {} }
        let store = await openedBoard(source)
        let engine = Engine()
        engine.result = .created(boardScreenID: "ds-empty", width: 390, height: 844)
        let model = PasteCodeModel()
        model.code = "<p>Hi</p>"
        var opened: [String] = []
        let added = await model.add(engine: engine, store: store) { opened.append($0) }
        let frame = try #require(store.elements.first)
        #expect(added)
        #expect(frame.x == 0)
        #expect(frame.y == 0)
        #expect(frame.width == 390)
        #expect(frame.height == 844)
        #expect(opened == [frame.id])
        #expect(store.selection == [frame.id])
        #expect(engine.calls == [Engine.Call(roomID: "room-1", name: "Pasted screen", code: "<p>Hi</p>", formFactor: "phone")])
    }

    @Test func errorKeepsTheDraftAndTheBoard() async {
        let source = FakeBoardSource()
        defer { withExtendedLifetime(source) {} }
        let store = await openedBoard(source)
        store.tool = .pen
        store.camera = BoardCamera(scrollX: 3, scrollY: 4, zoom: 2)
        store.edit { $0.append(box("keep", x: 12, y: 18, width: 20, height: 30)) }
        store.select(["keep"])
        let before = store.elements
        let camera = store.camera
        let engine = Engine()
        engine.result = .error("This code didn't run.")
        let model = PasteCodeModel()
        model.name = "Keep this"
        model.code = "<h1>Hi</h1>"
        model.formFactor = .desktop
        var opened: [String] = []

        let added = await model.add(engine: engine, store: store) { opened.append($0) }

        #expect(!added)
        #expect(opened.isEmpty)
        #expect(model.name == "Keep this")
        #expect(model.code == "<h1>Hi</h1>")
        #expect(model.formFactor == .desktop)
        #expect(model.message == "This code didn't run.")
        #expect(model.canAdd)
        #expect(store.elements == before)
        #expect(store.selection == ["keep"])
        #expect(store.camera == camera)
        #expect(store.tool == .pen)
        #expect(engine.calls == [Engine.Call(roomID: "room-1", name: "Keep this", code: "<h1>Hi</h1>", formFactor: "desktop")])
    }

    @Test func emptyCodeDoesNotPaste() async {
        let source = FakeBoardSource()
        defer { withExtendedLifetime(source) {} }
        let store = await openedBoard(source)
        let engine = Engine()
        let model = PasteCodeModel()
        model.name = "Nope"
        model.code = ""
        var opened: [String] = []
        let added = await model.add(engine: engine, store: store) { opened.append($0) }
        #expect(!added)
        #expect(opened.isEmpty)
        #expect(engine.calls.isEmpty)
        #expect(store.elements.isEmpty)
        #expect(model.name == "Nope")
        #expect(model.message == nil)
    }

    /// The store holds `source` weakly, so the caller keeps that object alive.
    private func openedBoard(_ source: FakeBoardSource) async -> BoardStore {
        let store = BoardStore(roomID: "room-1", source: source, ids: .counting(now: 1_000), clock: { 0 })
        await store.open()
        store.viewSize = CGSize(width: 1200, height: 800)
        return store
    }

    private func box(_ id: String, x: Double, y: Double, width: Double, height: Double) -> BoardElement {
        BoardElement(id: id, type: "rectangle", fields: [
            "x": .numeric(x), "y": .numeric(y), "width": .numeric(width), "height": .numeric(height),
        ])
    }

    @MainActor
    final class Engine: LiveEngine {
        struct Call: Equatable {
            var roomID: String
            var name: String
            var code: String
            var formFactor: String
        }

        var result = LivePasteResult.error("unset")
        var calls: [Call] = []

        func liveOpen(roomID _: String, boardScreenID _: String, boardHTML _: String?) async -> LiveOpenResult { .error("unused") }
        func liveInspect(session _: String, src _: String) async -> LiveInspectResult { .error("unused") }
        func liveTweak(session _: String, src _: String, field _: String, value _: String, index _: Int?) async -> LiveTweakResult { .error("unused") }
        func liveHistory(session _: String, undo _: Bool, src _: String?) async -> LiveTweakResult { .error("unused") }
        func liveSetCode(session _: String, files _: [String: String]) async -> LiveCodeResult { .error("unused") }
        func liveClose(session _: String) async -> LiveCloseResult { .error("unused") }

        func livePaste(roomID: String, name: String, code: String, formFactor: String) async -> LivePasteResult {
            calls.append(Call(roomID: roomID, name: name, code: code, formFactor: formFactor))
            return result
        }
    }
}
