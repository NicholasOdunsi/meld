import Foundation
import Testing
@testable import OrionAppCore

struct PrototypeFlowTests {
    private func plan() -> FlowPlan {
        FlowPlan(
            screens: [
                .init(key: "welcome", name: "Welcome", role: .main, from: nil, purpose: nil, samplePath: nil),
                .init(key: "signup", name: "Sign up", role: .main, from: nil, purpose: nil, samplePath: nil),
                .init(key: "done", name: "Done", role: .main, from: nil, purpose: nil, samplePath: nil),
                .init(key: "forgot", name: "Forgot", role: .side, from: "signup", purpose: nil, samplePath: nil),
                .init(key: "error", name: "Error", role: .side, from: "forgot", purpose: nil, samplePath: nil),
            ],
            links: [
                .init(from: "welcome", to: "signup", label: "Start"),
                .init(from: "signup", to: "done", label: "Plan continue"),
                .init(from: "forgot", to: "error", label: "Oops"),
            ])
    }

    private func flow(status: StreamFlow.Status, kind: StreamFlow.Kind = .design) -> StreamFlow {
        StreamFlow(id: "0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a", name: "Onboarding", kind: kind, status: status,
                   starID: nil, plan: plan())
    }

    private let screens = [
        StreamScreen(id: "W1", name: "Welcome!", state: .built, versionID: "v", formFactor: "mobile",
                     createdAt: .distantPast, updating: false, screenKey: "welcome",
                     links: [.init(label: "Get started", targetKey: "signup"),
                             .init(label: "Again", targetKey: "signup"),
                             .init(label: "Pricing", targetKey: "pricing")]),
        StreamScreen(id: "S2", name: "Sign up", state: .built, versionID: "v", formFactor: "mobile",
                     createdAt: .distantPast, updating: false, screenKey: "signup",
                     links: [.init(label: "Continue", targetKey: "done"),
                             .init(label: "Forgot password", targetKey: "forgot")]),
        StreamScreen(id: "D3", name: "Done", state: .building, versionID: nil, formFactor: "mobile",
                     createdAt: .distantPast, updating: false, screenKey: "done"),
    ]

    @Test func edgesComeFromBuiltScreensAndThePlanForTheRest() {
        let made = PrototypeFlow.make(flow: flow(status: .building), screens: screens)
        #expect(made.main.map(\.key) == ["welcome", "signup", "done"])
        #expect(made.main.map(\.screenID) == ["W1", "S2", nil])
        #expect(made.main[0].name == "Welcome!")
        #expect(made.side.map(\.node.key) == ["forgot", "error"])
        #expect(made.side.map(\.from) == ["signup", "forgot"])
        #expect(made.edges == [
            .init(from: "welcome", to: "signup", label: "Get started", isSide: false),
            .init(from: "signup", to: "done", label: "Continue", isSide: false),
            .init(from: "signup", to: "forgot", label: "Forgot password", isSide: true),
            .init(from: "forgot", to: "error", label: "Oops", isSide: true),
        ])
    }

    @Test func aReadyFlowDropsScreensThatWereDeleted() {
        let made = PrototypeFlow.make(flow: flow(status: .ready), screens: screens)
        #expect(made.main.map(\.key) == ["welcome", "signup"])
        #expect(made.side.isEmpty)
        #expect(made.edges == [.init(from: "welcome", to: "signup", label: "Get started", isSide: false)])
    }

    @Test func siteEdgesComeFromThePlan() {
        let made = PrototypeFlow.make(flow: flow(status: .ready, kind: .site), screens: screens)
        #expect(made.main.allSatisfy { $0.screenID == nil })
        #expect(made.edges.map(\.label) == ["Start", "Plan continue", "Oops"])
    }

    @Test func helpers() {
        let made = PrototypeFlow.make(flow: flow(status: .building), screens: screens)
        #expect(made.start?.key == "welcome")
        #expect(made.node(key: nil)?.key == "welcome")
        #expect(made.node(key: "forgot")?.key == "forgot")
        #expect(made.node(key: "gone")?.key == "welcome")
        #expect(made.sides(of: "signup").map(\.key) == ["forgot"])
        #expect(made.screenCount == 5)
        #expect(made.start.flatMap(PrototypeFlow.boardScreenID(for:)) == "ds-w1")
        #expect(made.node(key: "done").flatMap(PrototypeFlow.boardScreenID(for:)) == nil)
    }
}
