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

    @Test func framesHideThePanel() {
        let frame = BoardElement(id: "f", type: "frame", fields: [:])
        #expect(!ShapePanelModel(selected: [frame]).controls.panel)
    }
}
