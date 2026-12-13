import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct FlowMapLayoutTests {
    private let frame = CGSize(width: 390, height: 844)

    private func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.001 }

    private func node(_ key: String) -> PrototypeFlow.Node {
        PrototypeFlow.Node(key: key, name: key, screenID: key, samplePath: nil)
    }

    private var flow: PrototypeFlow {
        PrototypeFlow(
            id: "f", name: "Onboarding", kind: .design,
            main: [node("welcome"), node("signup"), node("done")],
            side: [.init(node: node("forgot"), from: "signup"), .init(node: node("terms"), from: "signup"),
                   .init(node: node("error"), from: "forgot")],
            edges: [
                .init(from: "welcome", to: "signup", label: "Get started", isSide: false),
                .init(from: "signup", to: "done", label: "Continue", isSide: false),
                .init(from: "signup", to: "forgot", label: "Forgot password", isSide: true),
                .init(from: "forgot", to: "error", label: "Oops", isSide: true),
                .init(from: "done", to: "welcome", label: "Start over", isSide: false),
                .init(from: "forgot", to: "signup", label: "Back to sign up", isSide: false),
            ])
    }

    @Test func mainNodesSitInOneRow() throws {
        let map = FlowMapLayout.layout(flow: flow, openSides: [], frameSize: frame)
        #expect(map.nodes.filter { !$0.isSide }.map(\.key) == ["welcome", "signup", "done"])
        let xs = map.nodes.filter { !$0.isSide }.map(\.rect.minX)
        #expect(close(xs[0], 0) && close(xs[1], 604.5) && close(xs[2], 1209))
        #expect(map.nodes.allSatisfy { $0.rect.minY == 0 && $0.rect.size == frame })
    }

    @Test func closedSidesBecomeOneChip() throws {
        let map = FlowMapLayout.layout(flow: flow, openSides: [], frameSize: frame)
        #expect(map.nodes.count == 3)
        #expect(map.chips.count == 1)
        let chip = try #require(map.chips.first)
        #expect(chip.from == "signup")
        #expect(chip.count == 2)
        #expect(chip.title == "+2 more")
        #expect(close(chip.rect.midX, 799.5))
        #expect(close(chip.rect.minY, 860))
        #expect(chip.rect.size == FlowMapLayout.chipSize)
        // The "Start over" arrow dips under the row; its label sits 0.15 of a screen below, and the map holds it.
        #expect(close(map.size.width, 1599) && close(map.size.height, 844 + 126.6 + 16))
        #expect(map.edges.map(\.label) == ["Get started", "Continue", "Start over"])
    }

    @Test func openSidesSitSmallerInARowBelow() throws {
        let map = FlowMapLayout.layout(flow: flow, openSides: ["signup"], frameSize: frame)
        let forgot = try #require(map.node("forgot"))
        let terms = try #require(map.node("terms"))
        #expect(forgot.isSide)
        #expect(close(forgot.rect.width, 312) && close(forgot.rect.height, 675.2))
        #expect(close(forgot.rect.minX, 604.5) && close(forgot.rect.minY, 1055))
        #expect(close(terms.rect.minX, 978.9))
        #expect(map.node("error") == nil)
        let chip = try #require(map.chips.first)
        #expect(chip.from == "forgot")
        #expect(close(chip.rect.minY, 1746.2))
        #expect(close(map.size.height, 1778.2))
    }

    @Test func aSecondLevelOpensUnderItsSide() throws {
        let map = FlowMapLayout.layout(flow: flow, openSides: ["signup", "forgot"], frameSize: frame)
        let error = try #require(map.node("error"))
        #expect(close(error.rect.minX, 604.5) && close(error.rect.minY, 1941.2))
        #expect(map.chips.isEmpty)
        #expect(close(map.size.height, 2616.4))
    }

    @Test func mainArrowsAreStraightAt62PercentWithTheLabelAbove() throws {
        let map = FlowMapLayout.layout(flow: flow, openSides: [], frameSize: frame)
        let edge = try #require(map.edges.first { $0.label == "Get started" })
        #expect(edge.control1 == nil && edge.control2 == nil)
        #expect(close(edge.start.x, 390) && close(edge.end.x, 604.5))
        #expect(close(edge.start.y, 523.28) && close(edge.end.y, 523.28))
        #expect(close(edge.labelPoint.x, 497.25) && close(edge.labelPoint.y, 509.28))
    }

    @Test func arrowsBackToAnEarlierScreenRunUnderTheRow() throws {
        let map = FlowMapLayout.layout(flow: flow, openSides: [], frameSize: frame)
        let back = try #require(map.edges.first { $0.label == "Start over" })
        #expect(close(back.start.x, 1209 + 331.5) && close(back.start.y, 844))
        #expect(close(back.end.x, 331.5) && close(back.end.y, 844))
        #expect(back.control1.map { close($0.y, 844 + 168.8) } == true)
        #expect(close(back.labelPoint.x, 936) && close(back.labelPoint.y, 844 + 126.6))
        // Clear of the "+N more" chip in the middle of a screen's bottom.
        #expect(back.end.x > 195 + FlowMapLayout.chipSize.width / 2)
    }

    @Test func sideEdgesCurveFromBottomToTop() throws {
        let map = FlowMapLayout.layout(flow: flow, openSides: ["signup"], frameSize: frame)
        let edge = try #require(map.edges.first { $0.label == "Forgot password" })
        #expect(edge.isSide)
        #expect(close(edge.start.x, 799.5) && close(edge.start.y, 844))
        #expect(close(edge.end.x, 760.5) && close(edge.end.y, 1055))
        #expect(edge.control1.map { close($0.x, 799.5) } == true)
        #expect(edge.control2.map { close($0.x, 760.5) } == true)
        // A third of the way down, nearer the screen it leaves.
        #expect(edge.labelPoint.y > 844 && edge.labelPoint.y < 949.5)
        let up = try #require(map.edges.first { $0.label == "Back to sign up" })
        #expect(close(up.start.y, 1055) && close(up.end.y, 844))
        // The way back up runs right of the way down, and its label sits nearer the side screen.
        #expect(close(up.start.x, 760.5 + 0.22 * 312) && close(up.end.x, 799.5 + 0.22 * 390))
        #expect(up.labelPoint.y > 949.5)
        #expect(up.labelPoint.y - edge.labelPoint.y > FlowMapLayout.chipSize.height)
    }

    @Test func labelsHideBelowFortyPercentZoom() {
        #expect(FlowMapLayout.showsLabels(atZoom: 0.39) == false)
        #expect(FlowMapLayout.showsLabels(atZoom: 0.4))
        #expect(FlowMapLayout.showsLabels(atZoom: 1))
    }
}
