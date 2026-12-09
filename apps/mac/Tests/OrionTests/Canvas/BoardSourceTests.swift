import Foundation
import OrionAppCore
import Testing
@testable import Orion

private let boardTestTabs = [FrameTab(id: "main", projectID: "p1", name: "Main", createdAt: "1")]

@MainActor
struct BoardSourceTests {
    private func frame() throws -> (FrameModel, FakeFrameCommander) {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(FrameSnapshot(workspaceID: "ws", path: "/ws/rooms/main",
                                   projects: [FrameProject(id: "p1", name: "Orion", icon: "rocket", color: "teal")],
                                   tabs: boardTestTabs, hasTasteUpdates: false))
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
        ])))
        return (frame, commander)
    }

    @Test func readsThroughTheStreamHandler() async throws {
        let (frame, commander) = try frame()
        commander.stringReplies = [#"{"status":"ok","revision":2,"elements":[],"screens":[]}"#]
        let result = await frame.readBoard(roomID: "main")
        #expect(result == .ok(revision: 2, document: BoardDocument()))
        #expect(commander.stringCalls.first?.body.contains("__orionStream?.readBoard") == true)
        #expect(commander.stringCalls.first?.arguments["roomId"] as? String == "main")
    }

    @Test func refusesAnotherRoom() async throws {
        let (frame, commander) = try frame()
        #expect(await frame.readBoard(roomID: "other") == .failed)
        #expect(await frame.saveBoard(roomID: "other", expectedRevision: 0, document: Data()) == .failed)
        #expect(commander.stringCalls.isEmpty)
    }

    @Test func savesTheDocumentAsText() async throws {
        let (frame, commander) = try frame()
        commander.stringReplies = [#"{"status":"saved","revision":3}"#]
        let result = await frame.saveBoard(roomID: "main", expectedRevision: 2, document: Data(#"{"version":1}"#.utf8))
        #expect(result == .saved(revision: 3))
        let arguments = try #require(commander.stringCalls.first?.arguments)
        #expect(arguments["expectedRevision"] as? Int == 2)
        #expect(arguments["document"] as? String == #"{"version":1}"#)
    }

    @Test func noReplyIsAFailure() async throws {
        let (frame, _) = try frame()
        #expect(await frame.readBoard(roomID: "main") == .failed)
    }
}
