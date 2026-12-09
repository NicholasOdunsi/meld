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

    @Test func oneStorePerRoom() {
        let frame = FrameModel()
        #expect(frame.boardStore(for: "a") === frame.boardStore(for: "a"))
        #expect(frame.boardStore(for: "a") !== frame.boardStore(for: "b"))
    }
}
