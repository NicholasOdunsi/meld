import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct NativeCanvasWiringTests {
    @Test func aMissingKeyReadsAsOnAndAStoredFalseStaysOff() {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: NativeCanvas.defaultsKey)
        defer {
            if let previous {
                defaults.set(previous, forKey: NativeCanvas.defaultsKey)
            } else {
                defaults.removeObject(forKey: NativeCanvas.defaultsKey)
            }
        }
        defaults.removeObject(forKey: NativeCanvas.defaultsKey)
        #expect(NativeCanvas.isOn)
        defaults.set(false, forKey: NativeCanvas.defaultsKey)
        #expect(NativeCanvas.isOn == false)
        defaults.set(true, forKey: NativeCanvas.defaultsKey)
        #expect(NativeCanvas.isOn)
    }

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

        // Read and put back the key with no await in between. Other tests run while this
        // one yields, and a value read earlier, or restored later, could be theirs.
        let old = defaults.object(forKey: NativeCanvas.defaultsKey)
        defaults.set(true, forKey: NativeCanvas.defaultsKey)
        frame.rerouteProjectCanvas()
        defaults.set(false, forKey: NativeCanvas.defaultsKey)
        frame.rerouteProjectCanvas()
        if let old {
            defaults.set(old, forKey: NativeCanvas.defaultsKey)
        } else {
            defaults.removeObject(forKey: NativeCanvas.defaultsKey)
        }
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

    @Test func aNewDesignLandsToTheRightOfTheBoard() {
        let screen = StreamScreen(
            id: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE", name: "Sign in", state: .built,
            versionID: nil, formFactor: "mobile", createdAt: Date(timeIntervalSince1970: 0), updating: false)
        let building = StreamScreen(
            id: "BBBBBBBB-BBBB-CCCC-DDDD-EEEEEEEEEEEE", name: "Later", state: .building,
            versionID: nil, formFactor: "desktop", createdAt: Date(timeIntervalSince1970: 0), updating: true)
        let ids = BoardIDs.counting(now: 1)
        let existing = BoardFactory.frame(rect: CGRect(x: 0, y: 0, width: 100, height: 50), name: "Frame", ids: ids)
        let added = BoardScreenFrames.missing(screens: [screen, building], elements: [existing], ids: ids)
        #expect(added.count == 1)
        #expect(added[0].x == 180)
        #expect(added[0].width == 390 && added[0].height == 844)
        #expect(BoardFactory.screenID(fromLink: added[0].link) == "ds-aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")
        #expect(BoardScreenFrames.missing(screens: [screen], elements: [existing] + added, ids: ids).isEmpty)
    }
}
