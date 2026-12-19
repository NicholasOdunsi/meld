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

    @Test func aBoardKeepsTheBriefAndAsksBelowPointSeven() {
        let low = WalyActionChoice.parse([
            "action": "board",
            "confidence": 0.69,
            "title": "Design system",
            "brief": "  Colours and fonts  ",
        ])
        guard case .board(let title, let brief, true) = low else {
            Issue.record("expected a confirmation")
            return
        }
        #expect(title == "Design system")
        #expect(brief == "Colours and fonts")

        let sure = WalyActionChoice.parse([
            "action": "board",
            "confidence": 0.7,
            "brief": "A mood board",
        ])
        guard case .board(let untitled, let mood, false) = sure else {
            Issue.record("0.7 does not ask first")
            return
        }
        #expect(untitled == nil)
        #expect(mood == "A mood board")

        let journey = String(repeating: "a", count: 1_000)
        guard case .board(_, let exact, false) = WalyActionChoice.parse([
            "action": "board", "confidence": 0.8, "brief": journey,
        ]) else {
            Issue.record("a 1,000-character brief is the contract maximum")
            return
        }
        #expect(exact.utf16.count == 1_000)
    }

    @Test func aBoardWithoutABriefFallsBack() {
        #expect(isFallback(WalyActionChoice.parse(["action": "board", "confidence": 0.94, "title": "Design system"])))
        #expect(isFallback(WalyActionChoice.parse(["action": "board", "confidence": 0.94, "brief": "   "])))
        #expect(isFallback(WalyActionChoice.parse(["action": "board", "confidence": 0.94, "brief": NSNull()])))
        #expect(isFallback(WalyActionChoice.parse([
            "action": "board", "confidence": 0.94, "brief": String(repeating: "a", count: 1_001),
        ])))
    }

    @Test func createScreenAndVariationsKeepTheirKind() {
        guard case .createScreen(let title, false) = WalyActionChoice.parse([
            "action": "create_screen", "confidence": 0.9, "title": "Settings",
        ]) else {
            Issue.record("expected create_screen")
            return
        }
        #expect(title == "Settings")

        guard case .variations(_, let count, false) = WalyActionChoice.parse([
            "action": "variations", "confidence": 0.88, "variationCount": 5,
        ]) else {
            Issue.record("expected variations")
            return
        }
        #expect(count == 5)
        #expect(isFallback(WalyActionChoice.parse(["action": "prototype", "confidence": 0.9])))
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
