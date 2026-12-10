import Foundation
import Testing
@testable import Orion
@testable import OrionAppCore

struct WalyActionChoiceTests {
    @Test func editElementKeepsTheEditAndAsksBelowPointSeven() {
        let low = WalyActionChoice.parse([
            "action": "edit_element",
            "confidence": 0.69,
            "edit": ["kind": "color", "value": "#ef4444"],
        ])
        guard case .editElement(let edit, true) = low else {
            Issue.record("expected a confirmation")
            return
        }
        #expect(edit == WalyElementEdit(kind: .color, value: "#ef4444"))

        let sure = WalyActionChoice.parse([
            "action": "edit_element",
            "confidence": 0.7,
            "edit": ["kind": "remove"],
        ])
        guard case .editElement(let removal, false) = sure else {
            Issue.record("0.7 does not ask first")
            return
        }
        #expect(removal.kind == .remove)

        let move = WalyActionChoice.parse([
            "action": "edit_element",
            "confidence": 0.91,
            "edit": ["kind": "move", "position": "after"],
        ])
        guard case .editElement(let moved, false) = move else {
            Issue.record("expected a move")
            return
        }
        #expect(moved.position == .after)
    }

    @Test func aBrokenEditElementFallsBack() {
        #expect(isFallback(WalyActionChoice.parse(["action": "edit_element", "confidence": 0.9])))
        #expect(isFallback(WalyActionChoice.parse([
            "action": "edit_element", "confidence": 0.9, "edit": ["kind": "color"],
        ])))
        #expect(isFallback(WalyActionChoice.parse([
            "action": "edit_element", "confidence": 0.9, "edit": ["kind": "move"],
        ])))
        #expect(isFallback(WalyActionChoice.parse(["action": "edit_element", "confidence": 0.4, "edit": NSNull()])))
    }

    private func isFallback(_ choice: WalyActionChoice) -> Bool {
        if case .fallback = choice { return true }
        return false
    }
}
