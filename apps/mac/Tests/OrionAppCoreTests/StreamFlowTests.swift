import Foundation
import Testing
@testable import OrionAppCore

struct StreamFlowTests {
    private func row(_ overrides: [String: Any] = [:], screens: [[String: Any]]? = nil, links: [[String: Any]]? = nil) -> [String: Any] {
        var row: [String: Any] = [
            "id": "0B9A6C1E-2F43-4C1D-9A51-0F1E2D3C4B5A", "name": " Onboarding ", "kind": "design",
            "status": "building", "starId": NSNull(),
            "plan": [
                "screens": screens ?? [
                    ["key": "welcome", "name": "Welcome", "role": "main", "from": NSNull(), "purpose": "Say hi"],
                    ["key": "signup", "name": "Sign up", "role": "main", "from": NSNull()],
                    ["key": "forgot", "name": "Forgot password", "role": "side", "from": "signup"],
                ],
                "links": links ?? [
                    ["from": "welcome", "to": "signup", "label": "Get started"],
                    ["from": "signup", "to": "forgot", "label": "Forgot password"],
                ],
            ],
        ]
        for (key, value) in overrides { row[key] = value }
        return row
    }

    @Test func decodesAFlow() throws {
        let flow = try #require(StreamFlow.decode(row()))
        #expect(flow.id == "0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a")
        #expect(flow.name == "Onboarding")
        #expect(flow.kind == .design)
        #expect(flow.status == .building)
        #expect(flow.starID == nil)
        #expect(flow.plan.screens.map(\.key) == ["welcome", "signup", "forgot"])
        #expect(flow.plan.screens[0].purpose == "Say hi")
        #expect(flow.plan.screens[2].from == "signup")
        #expect(flow.plan.links == [FlowPlan.Link(from: "welcome", to: "signup", label: "Get started"),
                                    FlowPlan.Link(from: "signup", to: "forgot", label: "Forgot password")])
        #expect(flow.plan.entryFrom == nil)
        #expect(flow.plan.exitTo == nil)
    }

    @Test func readsWhereAFlowHandsOff() throws {
        var fields = row()
        var plan = try #require(fields["plan"] as? [String: Any])
        plan["entryFrom"] = "home"
        plan["exitTo"] = NSNull()
        fields["plan"] = plan
        let flow = try #require(StreamFlow.decode(fields))
        #expect(flow.plan.entryFrom == "home")
        #expect(flow.plan.exitTo == nil)
    }

    @Test func dropsAFlowItCantDraw() {
        #expect(StreamFlow.decode(row(["id": "not-a-uuid"])) == nil)
        #expect(StreamFlow.decode(row(["name": "  "])) == nil)
        #expect(StreamFlow.decode(row(["kind": "diagram"])) == nil)
        #expect(StreamFlow.decode(row(["status": "done"])) == nil)
        #expect(StreamFlow.decode(row(screens: [["key": "a", "name": "A", "role": "side", "from": "b"]])) == nil)
    }

    @Test func dropsBadScreensAndLinks() throws {
        let flow = try #require(StreamFlow.decode(row(
            screens: [
                ["key": "welcome", "name": "Welcome", "role": "main"],
                ["key": "Bad Key", "name": "Bad", "role": "main"],
                ["key": "welcome", "name": "Again", "role": "main"],
                ["key": "orphan", "name": "Orphan", "role": "side", "from": "nowhere"],
                ["key": "loop-a", "name": "A", "role": "side", "from": "loop-b"],
                ["key": "loop-b", "name": "B", "role": "side", "from": "loop-a"],
                ["key": "help", "name": "Help", "role": "side", "from": "welcome"],
                ["key": "deep", "name": "Deep", "role": "side", "from": "help"],
            ],
            links: [
                ["from": "welcome", "to": "help", "label": "Help"],
                ["from": "welcome", "to": "missing", "label": "Gone"],
                ["from": "welcome", "to": "welcome", "label": "Self"],
                ["from": "help", "to": "deep", "label": String(repeating: "x", count: 81)],
            ])))
        #expect(flow.plan.screens.map(\.key) == ["welcome", "help", "deep"])
        #expect(flow.plan.links.map(\.to) == ["help"])
    }

    @Test func keepsAtMostTwelveScreens() throws {
        let screens: [[String: Any]] = (0..<20).map { ["key": "s\($0)", "name": "S\($0)", "role": "main"] }
        let flow = try #require(StreamFlow.decode(row(screens: screens, links: [])))
        #expect(flow.plan.screens.count == FlowPlan.maxScreens)
    }

    @Test func readsSiteRoutes() throws {
        let flow = try #require(StreamFlow.decode(row(
            ["kind": "site", "status": "ready", "starId": "star-1"],
            screens: [
                ["key": "/products", "name": "Products", "role": "main", "samplePath": "/products"],
                ["key": "/products/[id]", "name": "Product", "role": "main", "samplePath": "/products/kettle"],
            ],
            links: [["from": "/products", "to": "/products/[id]", "label": "Open"]])))
        #expect(flow.kind == .site)
        #expect(flow.starID == "star-1")
        #expect(flow.plan.screens[1].samplePath == "/products/kettle")
        #expect(flow.plan.links.count == 1)
    }

    @Test func theSnapshotCarriesFlowsWhenSent() throws {
        let base: [String: Any] = ["roomId": "r1", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true]]
        #expect(try #require(StreamSnapshot.decode(base)).flows.isEmpty)
        var withFlows = base
        withFlows["flows"] = [row(), row(["id": "bad"])]
        #expect(try #require(StreamSnapshot.decode(withFlows)).flows.map(\.name) == ["Onboarding"])
    }
}
