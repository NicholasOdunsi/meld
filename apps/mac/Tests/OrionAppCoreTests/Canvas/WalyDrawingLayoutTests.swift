import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct WalyDrawingLayoutTests {
    @Test func aThreeNodeDrawingHasShapesLabelsArrowsAndBindings() throws {
        let elements = WalyDrawingLayout.elements(taskID: "new", drawing: signUpDrawing(), ids: BoardIDs.counting(now: 1))
        #expect(elements.compactMap { $0.id.hasPrefix("waly-new:") ? $0.id : nil } == [
            "waly-new:title", "waly-new:node:form", "waly-new:node:check", "waly-new:node:help",
            "waly-new:edge:form:check", "waly-new:edge:form:help",
        ])
        let title = try #require(elements.first { $0.id == WalyDrawingLayout.anchorID(taskID: "new") })
        #expect(elements[0].id == title.id)
        #expect(title.kind == .text && title.text == "Sign up" && title.x == 0 && title.y == 0 && title.fontSize == 26)
        #expect(title.width == Double("Sign up".count) * 26 * 0.6)
        #expect(elements.count { $0.kind == .text && $0.containerID == nil } == 1)
        #expect(elements.count { $0.kind == .text && $0.containerID != nil } == 3)
        #expect(elements.count { $0.kind == .arrow } == 2)
        #expect(elements.count { $0.kind == .rectangle } == 2)
        #expect(elements.count { $0.kind == .diamond } == 1)

        let form = try #require(elements.first { $0.id == "waly-new:node:form" })
        let check = try #require(elements.first { $0.id == "waly-new:node:check" })
        let help = try #require(elements.first { $0.id == "waly-new:node:help" })
        #expect(form.kind == .rectangle && form.strokeStyle == "solid" && form.x == 0 && form.y == 64)
        #expect(form.width == 240 && form.height == 120)
        #expect(check.kind == .diamond && check.x == 340 && check.y == 64)
        #expect(help.kind == .rectangle && help.strokeStyle == "dashed" && help.x == 0 && help.y == 274)

        let formLabel = try #require(elements.first { $0.containerID == form.id && $0.kind == .text })
        #expect(formLabel.textAlign == "center" && formLabel.verticalAlign == "middle" && formLabel.fontSize == 18)
        #expect(formLabel.width == Double("Fill out the form".count) * 18 * 0.6)
        #expect(formLabel.height == 18 * 1.25)
        #expect(form.boundElements.contains(BoardBoundRef(id: formLabel.id, type: "text")))
        #expect(abs(formLabel.x + formLabel.width / 2 - (form.x + form.width / 2)) < 0.01)
        #expect(abs(formLabel.y + formLabel.height / 2 - (form.y + form.height / 2)) < 0.01)

        let across = try #require(elements.first { $0.id == "waly-new:edge:form:check" })
        let down = try #require(elements.first { $0.id == "waly-new:edge:form:help" })
        #expect(across.startBinding == BoardBinding(elementID: form.id, focus: 0, gap: 4))
        #expect(across.endBinding == BoardBinding(elementID: check.id, focus: 0, gap: 4))
        #expect(across.x == 240 && across.y == 124)
        #expect(across.points == [BoardPoint(x: 0, y: 0), BoardPoint(x: 100, y: 0)])
        #expect(down.x == 120 && down.y == 184)
        #expect(down.points == [BoardPoint(x: 0, y: 0), BoardPoint(x: 0, y: 90)])
        #expect(form.boundElements.contains(BoardBoundRef(id: across.id, type: "arrow")))
        #expect(form.boundElements.contains(BoardBoundRef(id: down.id, type: "arrow")))
        #expect(check.boundElements.contains(BoardBoundRef(id: across.id, type: "arrow")))
        #expect(help.boundElements.contains(BoardBoundRef(id: down.id, type: "arrow")))
    }

    @Test func aDrawingWhoseColumnsStartAtTwoStartsAtXZero() throws {
        let drawing = WalyDrawingSpec(
            title: "Later",
            nodes: [
                .init(id: "end", label: "Done", shape: "terminal", column: 2, row: 4),
                .init(id: "next", label: "Next", shape: "box", column: 3, row: 4),
            ],
            edges: [.init(from: "next", to: "end", label: nil)])
        let elements = WalyDrawingLayout.elements(taskID: "later", drawing: drawing, ids: BoardIDs.counting(now: 1))
        let end = try #require(elements.first { $0.id == "waly-later:node:end" })
        let next = try #require(elements.first { $0.id == "waly-later:node:next" })
        #expect(end.kind == .ellipse && end.x == 0 && end.y == 64)
        #expect(next.x == 340 && next.y == 64)
        let arrow = try #require(elements.first { $0.id == "waly-later:edge:next:end" })
        #expect(arrow.x == 460 && arrow.y == 124)
        #expect(arrow.points == [BoardPoint(x: 0, y: 0), BoardPoint(x: -340, y: 0)])
        #expect(arrow.startBinding == BoardBinding(elementID: next.id, focus: 0, gap: 4))
        #expect(arrow.endBinding == BoardBinding(elementID: end.id, focus: 0, gap: 4))
    }

    @Test func anEdgeLabelSitsAtTheArrowMidpoint() throws {
        let drawing = WalyDrawingSpec(
            title: "Choice",
            nodes: [
                .init(id: "form", label: "Form", shape: "box", column: 0, row: 0),
                .init(id: "check", label: "Check", shape: "decision", column: 1, row: 0),
            ],
            edges: [.init(from: "form", to: "check", label: "Yes\nNo")])
        let elements = WalyDrawingLayout.elements(taskID: "edge", drawing: drawing, ids: BoardIDs.counting(now: 1))
        let arrow = try #require(elements.first { $0.id == "waly-edge:edge:form:check" })
        let label = try #require(elements.first { $0.containerID == arrow.id })
        #expect(label.fontSize == 16 && label.textAlign == "center" && label.verticalAlign == "middle")
        #expect(label.width == Double(max(1, 3)) * 16 * 0.6)
        #expect(label.height == 2 * 16 * 1.25)
        #expect(arrow.boundElements.contains(BoardBoundRef(id: label.id, type: "text")))
        #expect(abs(label.x + label.width / 2 - 290) < 0.01)
        #expect(abs(label.y + label.height / 2 - 124) < 0.01)
    }

    @Test func positionPrefersTheRequestedOpenSpaceThenTheNearestClearEdge() throws {
        #expect(WalyDrawingLayout.position(near: CGPoint(x: 12, y: 34), size: CGSize(width: 80, height: 40), occupied: [])
            == CGPoint(x: 12, y: 34))
        let occupied = [CGRect(x: 0, y: 0, width: 320, height: 240)]
        #expect(WalyDrawingLayout.position(near: CGPoint(x: 480, y: 20), size: CGSize(width: 150, height: 90), occupied: occupied)
            == CGPoint(x: 480, y: 20))
        #expect(WalyDrawingLayout.position(near: CGPoint(x: 10, y: 185), size: CGSize(width: 150, height: 90), occupied: occupied)
            == CGPoint(x: 10, y: 320))

        let blocker = BoardElement(id: "block", type: "rectangle", fields: [
            "x": .int(0), "y": .int(0), "width": .int(320), "height": .int(240),
        ])
        let near = CGPoint(x: 10, y: 185)
        let laid = WalyDrawingLayout.elements(taskID: "blocked", drawing: signUpDrawing(), ids: BoardIDs.counting(now: 1))
        let laidBounds = try #require(BoardGeometry.bounds(of: laid))
        let spot = WalyDrawingLayout.position(near: near, size: laidBounds.size, occupied: occupied)
        let moved = WalyDrawingLayout.placed(
            taskID: "blocked", drawing: signUpDrawing(), near: near, existing: [blocker], ids: BoardIDs.counting(now: 1))
        let movedBounds = try #require(BoardGeometry.bounds(of: moved))
        #expect(movedBounds.minX == spot.x && movedBounds.minY == spot.y)
        #expect(spot != near)
    }

    @Test func parseReadsReadyPendingErrorAndGarbage() {
        let ready = WalyDrawingFetch.parse(
            #"{"status":"ready","drawing":{"title":"Sign up","nodes":[{"id":"form","label":"Fill","shape":"box","column":0,"row":0},{"id":"done","label":"Done","shape":"terminal","column":1,"row":0}],"edges":[{"from":"form","to":"done","label":null}]}}"#)
        guard case .ready(let drawing) = ready else {
            Issue.record("expected a ready drawing")
            return
        }
        #expect(drawing.title == "Sign up")
        #expect(drawing.nodes.map(\.shape) == ["box", "terminal"])
        #expect(drawing.nodes[1].column == 1 && drawing.nodes[1].row == 0)
        #expect(drawing.edges.first?.label == nil)
        #expect(WalyDrawingFetch.parse(#"{"status":"pending"}"#) == .pending)
        #expect(WalyDrawingFetch.parse(#"{"status":"error","message":"…"}"#) == .failed)
        #expect(WalyDrawingFetch.parse(#"{"status":"ready"}"#) == .failed)
        #expect(WalyDrawingFetch.parse(#"{"status":"failed"}"#) == .failed)
        #expect(WalyDrawingFetch.parse("nope") == .failed)
    }

    @Test func applyingTheSameTaskTwiceAddsTheElementsOnce() throws {
        let drawing = signUpDrawing()
        let first = WalyDrawingLayout.additions(
            taskID: "new", drawing: drawing, near: CGPoint(x: 5, y: 6), existing: [], ids: BoardIDs.counting(now: 1))
        let bounds = try #require(BoardGeometry.bounds(of: first))
        #expect(bounds.minX == 5 && bounds.minY == 6)
        #expect(first.contains { $0.id == "waly-new:title" })
        let second = WalyDrawingLayout.additions(
            taskID: "new", drawing: drawing, near: CGPoint(x: 80, y: 90), existing: first, ids: BoardIDs.counting(now: 1))
        #expect(second.isEmpty)
        var deleted = first
        let anchor = try #require(deleted.firstIndex { $0.id == "waly-new:title" })
        deleted[anchor].isDeleted = true
        let again = WalyDrawingLayout.additions(
            taskID: "new", drawing: drawing, near: .zero, existing: deleted, ids: BoardIDs.counting(now: 1))
        #expect(again.isEmpty)
    }

    private func signUpDrawing() -> WalyDrawingSpec {
        WalyDrawingSpec(
            title: "Sign up",
            nodes: [
                .init(id: "form", label: "Fill out the form", shape: "box", column: 0, row: 0),
                .init(id: "check", label: "Email valid?", shape: "decision", column: 1, row: 0),
                .init(id: "help", label: "Use a work email", shape: "note", column: 0, row: 1),
            ],
            edges: [
                .init(from: "form", to: "check", label: nil),
                .init(from: "form", to: "help", label: nil),
            ])
    }
}
