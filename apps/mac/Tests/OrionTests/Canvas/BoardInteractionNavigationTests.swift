import AppKit
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct BoardInteractionNavigationTests {
    private func ready() async -> (BoardStore, BoardInteraction) {
        let store = BoardStore(roomID: "main", source: FakeBoardSource(), ids: .counting(now: 1), clock: { 0 })
        await store.open()
        store.viewSize = CGSize(width: 800, height: 600)
        return (store, BoardInteraction(store: store))
    }

    @Test func twoFingerScrollPans() async {
        let (store, interaction) = await ready()
        interaction.scroll(dx: 30, dy: -20, precise: true, modifiers: [], at: .zero)
        #expect(store.camera.toView(.zero) == CGPoint(x: 30, y: -20))
    }

    @Test func commandScrollAndPinchZoomAroundThePointer() async {
        let (store, interaction) = await ready()
        let anchor = CGPoint(x: 400, y: 300)
        let before = store.camera.toScene(anchor)
        interaction.magnify(by: 0.5, at: anchor)
        #expect(store.camera.zoom == 1.5)
        let after = store.camera.toScene(anchor)
        #expect(abs(after.x - before.x) < 1e-9 && abs(after.y - before.y) < 1e-9)
        interaction.scroll(dx: 0, dy: 10, precise: true, modifiers: .command, at: anchor)
        #expect(store.camera.zoom > 1.5)
    }

    @Test func handToolDragPans() async {
        let (store, interaction) = await ready()
        store.tool = .hand
        interaction.mouseDown(at: CGPoint(x: 10, y: 10), modifiers: [], clickCount: 1)
        interaction.mouseDragged(to: CGPoint(x: 60, y: 30), modifiers: [])
        interaction.mouseUp(at: CGPoint(x: 60, y: 30), modifiers: [])
        #expect(store.camera.toView(.zero) == CGPoint(x: 50, y: 20))
    }
}
