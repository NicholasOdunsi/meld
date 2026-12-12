import Foundation
import Testing
@testable import OrionAppCore

struct WalyElementEditTests {
    @Test func parsesEachKindThatCarriesItsRequiredField() {
        #expect(WalyElementEdit.parse(["kind": "remove"]) == WalyElementEdit(kind: .remove))
        #expect(WalyElementEdit.parse(["kind": "color", "value": "#ef4444"])
                == WalyElementEdit(kind: .color, value: "#ef4444"))
        #expect(WalyElementEdit.parse(["kind": "text", "value": "Hello"])
                == WalyElementEdit(kind: .text, value: "Hello"))
        #expect(WalyElementEdit.parse(["kind": "backgroundColor", "value": "#ffffff"])
                == WalyElementEdit(kind: .backgroundColor, value: "#ffffff"))
        #expect(WalyElementEdit.parse(["kind": "fontSize", "value": "16"])
                == WalyElementEdit(kind: .fontSize, value: "16"))
        #expect(WalyElementEdit.parse(["kind": "addClasses", "value": "bg-red-500 px-2"])
                == WalyElementEdit(kind: .addClasses, value: "bg-red-500 px-2"))
        #expect(WalyElementEdit.parse(["kind": "removeClasses", "value": "px-2"])
                == WalyElementEdit(kind: .removeClasses, value: "px-2"))
        #expect(WalyElementEdit.parse(["kind": "move", "position": "after"])
                == WalyElementEdit(kind: .move, position: .after))
        #expect(WalyElementEdit.parse(["kind": "move", "position": "inside-start"])
                == WalyElementEdit(kind: .move, position: .insideStart))
        #expect(WalyElementEdit.parse(["kind": "insert", "snippet": "button", "position": "inside-end"])
                == WalyElementEdit(kind: .insert, snippet: .button, position: .insideEnd))
        #expect(WalyElementEdit.parse(["kind": "insert", "snippet": "image"])
                == WalyElementEdit(kind: .insert, snippet: .image))
        let longest = String(repeating: "a", count: 200)
        #expect(WalyElementEdit.parse(["kind": "text", "value": longest])?.value == longest)
    }

    @Test func rejectsAKindThatIsMissingWhatItNeeds() {
        #expect(WalyElementEdit.parse(["kind": "move"]) == nil)
        #expect(WalyElementEdit.parse(["kind": "move", "position": "beside"]) == nil)
        #expect(WalyElementEdit.parse(["kind": "insert"]) == nil)
        #expect(WalyElementEdit.parse(["kind": "insert", "snippet": "card"]) == nil)
        #expect(WalyElementEdit.parse(["kind": "color"]) == nil)
        #expect(WalyElementEdit.parse(["kind": "color", "value": NSNull()]) == nil)
        #expect(WalyElementEdit.parse(["kind": "text"]) == nil)
        #expect(WalyElementEdit.parse(["kind": "fontSize", "value": NSNull()]) == nil)
        #expect(WalyElementEdit.parse(["kind": "addClasses"]) == nil)
        #expect(WalyElementEdit.parse(["kind": "removeClasses", "value": NSNull()]) == nil)
        #expect(WalyElementEdit.parse(["kind": "backgroundColor"]) == nil)
        #expect(WalyElementEdit.parse(["kind": "text", "value": String(repeating: "a", count: 201)]) == nil)
        #expect(WalyElementEdit.parse(["kind": "paint", "value": "red"]) == nil)
        #expect(WalyElementEdit.parse([:]) == nil)
    }
}
