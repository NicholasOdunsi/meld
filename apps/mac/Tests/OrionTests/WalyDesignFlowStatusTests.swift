import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct WalyDesignFlowStatusTests {
    @Test func readsEveryFlowStatus() {
        #expect(WalyDesignFlowStatus.parse(["status": "queued", "flowId": "f1", "taskId": "t1"] as [String: Any])
                == .queued(flowID: "f1", taskID: "t1"))
        #expect(WalyDesignFlowStatus.parse(["status": "planning"] as [String: Any]) == .planning)
        #expect(WalyDesignFlowStatus.parse(["status": "building", "name": "Onboarding", "ready": 2, "total": 7] as [String: Any])
                == .building(name: "Onboarding", ready: 2, total: 7))
        #expect(WalyDesignFlowStatus.parse([
            "status": "building", "name": "Plan A Picnic", "ready": 4, "total": 4,
            "detail": "Adding the Plan A Picnic button to Home…",
        ] as [String: Any]) == .addingButton(name: "Plan A Picnic", ready: 4, total: 4,
                                             detail: "Adding the Plan A Picnic button to Home…"))
        #expect(WalyDesignFlowStatus.parse([
            "status": "ready", "flowId": "f1", "name": "Onboarding", "screenIds": ["s1", "s2"], "total": 2,
        ] as [String: Any]) == .ready(flowID: "f1", name: "Onboarding", screenIDs: ["s1", "s2"], total: 2))
        #expect(WalyDesignFlowStatus.parse(["status": "ready", "flowId": "f1"] as [String: Any])
                == .ready(flowID: "f1", name: "", screenIDs: [], total: 0))
        #expect(WalyDesignFlowStatus.parse(["status": "error", "message": "I couldn't plan that flow. Try again."] as [String: Any])
                == .failed("I couldn't plan that flow. Try again."))
    }

    @Test func treatsAnythingElseAsAFailure() {
        let bad: [Any?] = [
            nil,
            "ready",
            ["status": "queued", "flowId": "f1"] as [String: Any],
            ["status": "building", "ready": 3, "total": 2] as [String: Any],
            ["status": "building", "ready": 0, "total": 0] as [String: Any],
            ["status": "ready"] as [String: Any],
            ["status": "done"] as [String: Any],
        ]
        for value in bad {
            guard case .failed = WalyDesignFlowStatus.parse(value) else {
                Issue.record("\(String(describing: value)) should be a failure")
                continue
            }
        }
    }

    @Test func frameAsksThePageToPlanAndPollTheFlow() async throws {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(FrameSnapshot(
            workspaceID: "ws", path: "/ws/rooms/main",
            projects: [FrameProject(id: "p1", name: "Orion", icon: "rocket", color: "teal")],
            tabs: [FrameTab(id: "main", projectID: "p1", name: "Main", createdAt: "1")],
            hasTasteUpdates: false))
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
        ])))
        commander.flowReplies = [.queued(flowID: "f1", taskID: "t1"), .planning]

        let started = await frame.startWalyDesignFlow(roomID: "main", instruction: "Design onboarding",
                                                      docTitle: "Plan", docText: "Step one")
        #expect(started == .queued(flowID: "f1", taskID: "t1"))
        let polled = await frame.walyDesignFlowStatus(roomID: "main", flowID: "f1")
        #expect(polled == .planning)
        #expect(commander.flowCalls[0]["instruction"] as? String == "Design onboarding")
        #expect(commander.flowCalls[0]["docTitle"] as? String == "Plan")
        #expect(commander.flowCalls[0]["docText"] as? String == "Step one")
        #expect(commander.flowCalls[1]["flowId"] as? String == "f1")

        let withoutDoc = await frame.startWalyDesignFlow(roomID: "main", instruction: "Design", docTitle: nil, docText: nil)
        #expect(withoutDoc == WalyDesignFlowStatus.parse(nil))
        #expect(commander.flowCalls[2]["docText"] is NSNull)

        let otherRoom = await frame.walyDesignFlowStatus(roomID: "other", flowID: "f1")
        #expect(otherRoom == WalyDesignFlowStatus.parse(nil))
        #expect(commander.flowCalls.count == 3)
    }
}
