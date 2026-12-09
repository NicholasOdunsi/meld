// apps/mac/Tests/OrionAppCoreTests/Canvas/BoardElementTests.swift
import Foundation
import Testing
@testable import OrionAppCore

struct BoardElementTests {
    private func element(_ json: String) throws -> BoardElement {
        try JSONDecoder().decode(BoardElement.self, from: Data(json.utf8))
    }

    private func reencoded(_ element: BoardElement) throws -> [String: BoardValue] {
        let data = try JSONEncoder().encode(element)
        return try JSONDecoder().decode([String: BoardValue].self, from: data)
    }

    @Test func valuesKeepIntegersAsIntegers() throws {
        let value = try JSONDecoder().decode(BoardValue.self, from: Data(#"[1, 2.5, true, null, "x", {"a": 3}]"#.utf8))
        #expect(value == .array([.int(1), .number(2.5), .bool(true), .null, .string("x"), .object(["a": .int(3)])]))
        #expect(BoardValue.numeric(4) == .int(4))
        #expect(BoardValue.numeric(4.5) == .number(4.5))
        #expect(BoardValue.int(7).doubleValue == 7)
        #expect(BoardValue.number(7).intValue == 7)
        #expect(BoardValue.number(7.2).intValue == nil)
    }

    @Test func unknownKeysSurviveARoundTrip() throws {
        let original = try element(#"""
        {"id":"a","type":"rectangle","x":1,"y":2,"width":3,"height":4,"index":"a0",
         "zzz":{"nested":[1,2.5,"x",null,true]},"customData":{"keep":"me"}}
        """#)
        let raw = try reencoded(original)
        #expect(raw["zzz"] == .object(["nested": .array([.int(1), .number(2.5), .string("x"), .null, .bool(true)])]))
        #expect(raw["index"] == .string("a0"))
        #expect(raw["customData"] == .object(["keep": .string("me")]))
    }

    @Test func settingOneFieldChangesOnlyThatField() throws {
        var e = try element(#"{"id":"a","type":"ellipse","x":1,"y":2,"width":3,"height":4,"seed":9}"#)
        let before = e.raw
        e.x = 50
        var expected = before
        expected["x"] = .int(50)
        #expect(e.raw == expected)
    }

    @Test func readsTypedFieldsWithDefaults() throws {
        let e = try element(#"""
        {"id":"t","type":"text","x":0,"y":0,"width":10,"height":5,"text":"Hi","fontSize":28,
         "groupIds":["g1"],"frameId":"f1","containerId":null,"link":null,
         "startBinding":{"elementId":"r","focus":0.1,"gap":4},
         "boundElements":[{"id":"x","type":"arrow"}],"points":[[0,0],[10,-5.5]]}
        """#)
        #expect(e.kind == .text)
        #expect(e.text == "Hi")
        #expect(e.fontSize == 28)
        #expect(e.groupIDs == ["g1"])
        #expect(e.frameID == "f1")
        #expect(e.containerID == nil)
        #expect(e.link == nil)
        #expect(e.startBinding == BoardBinding(elementID: "r", focus: 0.1, gap: 4))
        #expect(e.boundElements == [BoardBoundRef(id: "x", type: "arrow")])
        #expect(e.points == [BoardPoint(x: 0, y: 0), BoardPoint(x: 10, y: -5.5)])
        #expect(e.opacity == 100)
        #expect(e.strokeColor == "#1e1e1e")
        #expect(e.backgroundColor == "transparent")
        #expect(e.isDeleted == false)
    }

    @Test func clearingAnOptionalWritesNull() throws {
        var e = try element(#"{"id":"a","type":"rectangle","frameId":"f"}"#)
        e.frameID = nil
        #expect(e.raw["frameId"] == .null)
        e.customData = nil
        #expect(e.raw["customData"] == nil)
        e.roundness = 3
        #expect(e.raw["roundness"] == .object(["type": .int(3)]))
        e.roundness = nil
        #expect(e.raw["roundness"] == .null)
    }

    @Test func unknownTypesAreKept() throws {
        let e = try element(#"{"id":"m","type":"magicframe"}"#)
        #expect(e.kind == .other("magicframe"))
        #expect(e.kind.rawValue == "magicframe")
    }

    @Test func rejectsElementsWithoutIdOrType() {
        #expect(BoardElement(raw: ["type": .string("rectangle")]) == nil)
        #expect(BoardElement(raw: ["id": .string(""), "type": .string("rectangle")]) == nil)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(BoardElement.self, from: Data(#"{"id":"a"}"#.utf8)) }
    }

    @Test func touchBumpsVersionNonceAndUpdated() throws {
        var e = try element(#"{"id":"a","type":"rectangle","version":4,"versionNonce":1,"updated":10}"#)
        e.touch(nowMilliseconds: 1_733_740_000_123, nonce: 77)
        #expect(e.version == 5)
        #expect(e.versionNonce == 77)
        #expect(e.raw["updated"] == .int(1_733_740_000_123))
    }

    @Test func copyChangesOnlyTheId() throws {
        let e = try element(#"{"id":"a","type":"rectangle","x":3}"#)
        let c = e.copy(id: "b")
        #expect(c.id == "b")
        #expect(c.x == 3)
        #expect(c.kind == .rectangle)
    }
}
