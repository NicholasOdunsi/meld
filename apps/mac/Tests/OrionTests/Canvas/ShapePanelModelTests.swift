import CoreGraphics
import OrionAppCore
import Testing
@testable import Orion

struct ShapePanelModelTests {
    private func rect(_ id: String, fill: String, width: Double) -> BoardElement {
        BoardElement(id: id, type: "rectangle", fields: ["backgroundColor": .string(fill), "strokeWidth": .numeric(width), "strokeColor": .string("#1e1e1e")])
    }

    @Test func agreesOrGoesBlank() {
        let same = ShapePanelModel(selected: [rect("a", fill: "#ff0000", width: 2), rect("b", fill: "#ff0000", width: 4)])
        #expect(same.fill == .some("#ff0000"))
        #expect(same.strokeWidth == nil)
        #expect(same.stroke == "#1e1e1e")
        #expect(same.controls.corners)
    }

    @Test func noneFillIsNotMixed() {
        let model = ShapePanelModel(selected: [rect("a", fill: "transparent", width: 2)])
        #expect(model.fill == .some(nil))
    }

    @Test func oneElementShowsItsBox() {
        var shape = rect("a", fill: "#ff0000", width: 2)
        shape.x = 10; shape.y = 20; shape.width = 120; shape.height = 80
        let geometry = ShapePanelModel(selected: [shape]).geometry
        #expect(geometry == ShapePanelGeometry(id: "a", box: CGRect(x: 10, y: 20, width: 120, height: 80), movable: true, resizable: true))
    }

    @Test func severalElementsHideTheBox() {
        let model = ShapePanelModel(selected: [rect("a", fill: "#ff0000", width: 2), rect("b", fill: "#ff0000", width: 2)])
        #expect(model.geometry == nil)
    }

    @Test func lockedRotatedAndTextBoxesFollowTheHandles() {
        var locked = rect("a", fill: "#ff0000", width: 2)
        locked.isLocked = true
        #expect(ShapePanelModel(selected: [locked]).geometry?.movable == false)
        #expect(ShapePanelModel(selected: [locked]).geometry?.resizable == false)
        var turned = rect("b", fill: "#ff0000", width: 2)
        turned.angle = 0.5
        #expect(ShapePanelModel(selected: [turned]).geometry?.movable == true)
        #expect(ShapePanelModel(selected: [turned]).geometry?.resizable == false)
        let text = BoardElement(id: "t", type: "text", fields: ["fontSize": .numeric(20)])
        #expect(ShapePanelModel(selected: [text]).geometry?.resizable == false)
    }

    @Test func framesHideThePanel() {
        let frame = BoardElement(id: "f", type: "frame", fields: [:])
        #expect(!ShapePanelModel(selected: [frame]).controls.panel)
    }
}
