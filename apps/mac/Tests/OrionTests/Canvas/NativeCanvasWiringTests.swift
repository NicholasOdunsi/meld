import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct NativeCanvasWiringTests {
    @Test func tabStaysOnConversationWhenNativeIsOn() {
        let defaults = UserDefaults.standard
        let old = defaults.object(forKey: NativeCanvas.defaultsKey)
        defer { defaults.set(old, forKey: NativeCanvas.defaultsKey) }
        let frame = FrameModel()
        defaults.set(false, forKey: NativeCanvas.defaultsKey)
        #expect(frame.canvasTab(visible: true) == "user-flows")
        defaults.set(true, forKey: NativeCanvas.defaultsKey)
        #expect(frame.canvasTab(visible: true) == "conversation")
        #expect(frame.canvasTab(visible: false) == "conversation")
    }

    @Test func flippingTheSwitchKeepsTheClassicCanvasOpen() async {
        let defaults = UserDefaults.standard
        let old = defaults.object(forKey: NativeCanvas.defaultsKey)
        defer { defaults.set(old, forKey: NativeCanvas.defaultsKey) }
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(FrameSnapshot(workspaceID: "ws", path: "/ws/rooms/main",
                                   projects: [FrameProject(id: "p1", name: "Orion", icon: "rocket", color: "teal")],
                                   tabs: [FrameTab(id: "main", projectID: "p1", name: "Main", createdAt: "1")],
                                   hasTasteUpdates: false))
        frame.openScreenInCanvas("s1")
        for _ in 0..<5 { await Task.yield() }
        commander.calls.removeAll()

        defaults.set(true, forKey: NativeCanvas.defaultsKey)
        frame.rerouteProjectCanvas()
        defaults.set(false, forKey: NativeCanvas.defaultsKey)
        frame.rerouteProjectCanvas()
        for _ in 0..<5 { await Task.yield() }

        #expect(frame.projectPanel == .canvas)
        #expect(frame.canvasScreenID == "s1")
        #expect(commander.navigatedPaths() == ["/ws/rooms/main?tab=conversation", "/ws/rooms/main?tab=user-flows"])
    }

    @Test func oneStorePerRoom() {
        let frame = FrameModel()
        #expect(frame.boardStore(for: "a") === frame.boardStore(for: "a"))
        #expect(frame.boardStore(for: "a") !== frame.boardStore(for: "b"))
    }
}
