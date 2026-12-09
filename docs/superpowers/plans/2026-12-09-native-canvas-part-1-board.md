# Native Canvas Part 1: the board, implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. Read `docs/superpowers/plans/2026-12-09-native-canvas-dispatch-guide.md` sections 3–4 first.

**Goal:** A native SwiftUI/AppKit Canvas board for a project's room that reads and saves the same Excalidraw board document the web uses, with pan/zoom, all drawing tools, selection editing, undo, images, and a Settings switch.

**Architecture:** Pure board logic (document, geometry, camera, edits, history, save scheduling) lives in `OrionAppCore/Canvas/` and is unit-tested. The Mac app's hidden web page reads and saves the board through two new bridge handlers that call the existing server actions. `Orion/Canvas/` holds the `BoardStore` (one per open board), a SwiftUI `Canvas` renderer, an AppKit event view for pointer/keyboard input, and the chrome.

**Tech Stack:** Swift 6.2, SwiftUI + AppKit (macOS 26), Swift Testing; TypeScript, Next.js server actions, zod, vitest.

## Global Constraints

- Board wire format: `{ "version": 1, "elements": [...], "screens": [...] }`, max 4,000,000 bytes, 5000 elements, 200 screens, screen HTML ≤ 200,000 UTF-16 units, screen id `^[a-z][a-z0-9_-]{0,63}$`.
- Elements are kept as raw JSON. Unknown keys and unknown element types must survive a load → edit → save unchanged.
- Every edited element: `version += 1`, new `versionNonce` (1…Int32.max), `updated` = now in ms.
- Zoom range 0.01–30. Camera maths: `view = (scene + scroll) × zoom`.
- New elements are written with `roughness: 0`. Rendering always uses clean lines.
- Pure code in `apps/mac/Sources/OrionAppCore/Canvas/` imports only Foundation/CoreGraphics (and `Synchronization` where shown).
- Swift tests: Swift Testing, under `apps/mac/Tests/OrionAppCoreTests/Canvas/` or `apps/mac/Tests/OrionTests/Canvas/`.
- Settings key `orion.nativeCanvas` (Bool, default false). Label: "Use the new Canvas".
- No drop shadows. Design-system tokens for all chrome.

## File map

```
apps/mac/Sources/OrionAppCore/Canvas/
  BoardValue.swift        1.1   any JSON value
  BoardElement.swift      1.1   raw-backed element + typed accessors
  BoardDocument.swift     1.2   whole board, limits, encode/decode
  BoardWire.swift         1.2   read/save results from the bridge
  BoardCamera.swift       1.3   scene⇄view, zoom
  BoardGeometry.swift     1.4   bounds, hit tests, marquee
  BoardTool.swift         1.5   tools + shortcuts
  BoardStyle.swift        1.5   current style, style changes, which controls apply
  BoardIDs.swift          1.5   id/nonce/clock makers
  BoardFactory.swift      1.5   new elements
  BoardEditing.swift      1.6   move, resize, delete, duplicate, order, style, frames
  BoardHistory.swift      1.7   undo/redo
  BoardSyncPlan.swift     1.7   when to save, retries, conflict
  BoardColor.swift        1.10  "#rrggbb" → RGBA, dark-mode ink
  BoardHandles.swift      1.11  resize handles
apps/mac/Sources/Orion/Canvas/
  FrameModel+Board.swift  1.8   BoardSource over the web bridge
  BoardStore.swift        1.9   the open board
  BoardRenderer.swift     1.10  draw elements
  BoardTextLayout.swift   1.10  text fonts + measuring
  NativeCanvasView.swift  1.10  the view
  BoardEventView.swift    1.10  AppKit input
  BoardInteraction.swift  1.10  input → store (nav) ; 1.11 select ; 1.12 create
  BoardInteraction+Select.swift 1.11
  BoardInteraction+Keys.swift   1.11
  BoardInteraction+Create.swift 1.12
  BoardTextEditor.swift   1.12
  Chrome/BoardChrome.swift      1.10 (banner) ; 1.13 (dock, zoom, panel)
  Chrome/CanvasDock.swift       1.13
  Chrome/ZoomControl.swift      1.13
  Chrome/ShapePanel.swift       1.13
  BoardImages.swift       1.14
  NativeCanvas.swift      1.15  settings key + host view used by Workspace/Project
apps/web/src/features/native/
  native-board-handlers.ts (+ .test.ts)  1.8
```

---

### Task 1.1: BoardValue and BoardElement

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/BoardValue.swift`
- Create: `apps/mac/Sources/OrionAppCore/Canvas/BoardElement.swift`
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/BoardElementTests.swift`

**Interfaces:**
- Produces:
  - `public enum BoardValue: Codable, Sendable, Hashable { case string(String), int(Int), number(Double), bool(Bool), array([BoardValue]), object([String: BoardValue]), null }` with `stringValue`, `intValue`, `doubleValue`, `boolValue`, `arrayValue`, `objectValue`, `static func numeric(_: Double) -> BoardValue`
  - `public struct BoardPoint: Equatable, Sendable { var x: Double; var y: Double }`
  - `public enum BoardElementKind: Equatable, Sendable` (`rectangle, ellipse, diamond, line, arrow, freedraw, text, image, frame, embeddable, other(String)`, `init(_ raw: String)`, `var rawValue: String`)
  - `public struct BoardBinding: Equatable, Sendable { elementID: String; focus: Double; gap: Double }`
  - `public struct BoardBoundRef: Equatable, Sendable { id: String; type: String }`
  - `public struct BoardElement: Codable, Equatable, Sendable, Identifiable` with `raw`, `init?(raw:)`, `init(id:type:fields:)`, `subscript(key:) -> BoardValue?`, `copy(id:)`, `touch(nowMilliseconds:nonce:)` and the typed properties listed in the code below.

- [ ] **Step 1: Write the failing tests**

```swift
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
        #expect(e.fontFamily == 5)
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
```

- [ ] **Step 2: Run the tests to confirm they fail**

Run: `cd apps/mac && swift test --filter BoardElementTests 2>&1 | tail -5`
Expected: compile errors (`cannot find 'BoardElement' in scope`).

- [ ] **Step 3: Write `BoardValue.swift`**

```swift
import Foundation

/// Any JSON value. Whole numbers stay `.int`, so a board written back looks like the one read.
public enum BoardValue: Codable, Sendable, Hashable {
    case string(String)
    case int(Int)
    case number(Double)
    case bool(Bool)
    case array([BoardValue])
    case object([String: BoardValue])
    case null

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Int.self) { self = .int(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([BoardValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: BoardValue].self)) }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    /// A whole number is stored as `.int`; anything else as `.number`.
    public static func numeric(_ value: Double) -> BoardValue {
        value.rounded() == value && abs(value) < 9_000_000_000_000_000 ? .int(Int(value)) : .number(value)
    }

    public var stringValue: String? { if case .string(let value) = self { value } else { nil } }
    public var boolValue: Bool? { if case .bool(let value) = self { value } else { nil } }
    public var arrayValue: [BoardValue]? { if case .array(let value) = self { value } else { nil } }
    public var objectValue: [String: BoardValue]? { if case .object(let value) = self { value } else { nil } }

    public var doubleValue: Double? {
        switch self {
        case .int(let value): Double(value)
        case .number(let value): value
        default: nil
        }
    }

    public var intValue: Int? {
        switch self {
        case .int(let value): value
        case .number(let value) where value.rounded() == value && abs(value) < 9_000_000_000_000_000: Int(value)
        default: nil
        }
    }
}
```

- [ ] **Step 4: Write `BoardElement.swift`**

```swift
import Foundation

public struct BoardPoint: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public enum BoardElementKind: Equatable, Sendable {
    case rectangle, ellipse, diamond, line, arrow, freedraw, text, image, frame, embeddable
    case other(String)

    private static let known: [String: BoardElementKind] = [
        "rectangle": .rectangle, "ellipse": .ellipse, "diamond": .diamond, "line": .line, "arrow": .arrow,
        "freedraw": .freedraw, "text": .text, "image": .image, "frame": .frame, "embeddable": .embeddable,
    ]

    public init(_ raw: String) { self = Self.known[raw] ?? .other(raw) }

    public var rawValue: String {
        switch self {
        case .rectangle: "rectangle"
        case .ellipse: "ellipse"
        case .diamond: "diamond"
        case .line: "line"
        case .arrow: "arrow"
        case .freedraw: "freedraw"
        case .text: "text"
        case .image: "image"
        case .frame: "frame"
        case .embeddable: "embeddable"
        case .other(let raw): raw
        }
    }
}

public struct BoardBinding: Equatable, Sendable {
    public var elementID: String
    public var focus: Double
    public var gap: Double
    public init(elementID: String, focus: Double, gap: Double) { self.elementID = elementID; self.focus = focus; self.gap = gap }
}

public struct BoardBoundRef: Equatable, Sendable {
    public var id: String
    public var type: String
    public init(id: String, type: String) { self.id = id; self.type = type }
}

/// One Excalidraw element. The JSON object is kept whole; typed properties read and
/// write single keys, so fields Orion doesn't know about are saved back untouched.
public struct BoardElement: Codable, Equatable, Sendable, Identifiable {
    public private(set) var raw: [String: BoardValue]

    public init?(raw: [String: BoardValue]) {
        guard let id = raw["id"]?.stringValue, !id.isEmpty,
              let type = raw["type"]?.stringValue, !type.isEmpty else { return nil }
        self.raw = raw
    }

    /// For new elements. `fields` must not contain "id" or "type"; they are set from the arguments.
    public init(id: String, type: String, fields: [String: BoardValue]) {
        var raw = fields
        raw["id"] = .string(id)
        raw["type"] = .string(type)
        self.raw = raw
    }

    public init(from decoder: any Decoder) throws {
        let raw = try [String: BoardValue](from: decoder)
        guard let element = BoardElement(raw: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Element needs an id and a type"))
        }
        self = element
    }

    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }

    /// Escape hatch for keys without a typed property (for example "endArrowhead").
    public subscript(key: String) -> BoardValue? {
        get { raw[key] }
        set { if key != "id" && key != "type" { raw[key] = newValue } }
    }

    public func copy(id: String) -> BoardElement {
        var copy = self
        copy.raw["id"] = .string(id)
        return copy
    }

    /// Marks the element as changed the way Excalidraw does.
    public mutating func touch(nowMilliseconds: Double, nonce: Int) {
        raw["version"] = .int(version + 1)
        raw["versionNonce"] = .int(nonce)
        raw["updated"] = .numeric(nowMilliseconds)
    }

    // MARK: Identity

    public var id: String { raw["id"]?.stringValue ?? "" }
    public var kind: BoardElementKind { BoardElementKind(raw["type"]?.stringValue ?? "") }

    // MARK: Geometry

    public var x: Double { get { number("x", 0) } set { setNumber("x", newValue) } }
    public var y: Double { get { number("y", 0) } set { setNumber("y", newValue) } }
    public var width: Double { get { number("width", 0) } set { setNumber("width", newValue) } }
    public var height: Double { get { number("height", 0) } set { setNumber("height", newValue) } }
    public var angle: Double { get { number("angle", 0) } set { setNumber("angle", newValue) } }

    /// Points of a line, arrow or pen stroke, measured from (x, y).
    public var points: [BoardPoint] {
        get {
            (raw["points"]?.arrayValue ?? []).compactMap { value in
                guard let pair = value.arrayValue, pair.count >= 2,
                      let x = pair[0].doubleValue, let y = pair[1].doubleValue else { return nil }
                return BoardPoint(x: x, y: y)
            }
        }
        set { raw["points"] = .array(newValue.map { .array([.numeric($0.x), .numeric($0.y)]) }) }
    }

    // MARK: Style

    public var strokeColor: String { get { string("strokeColor", "#1e1e1e") } set { raw["strokeColor"] = .string(newValue) } }
    public var backgroundColor: String { get { string("backgroundColor", "transparent") } set { raw["backgroundColor"] = .string(newValue) } }
    public var fillStyle: String { get { string("fillStyle", "solid") } set { raw["fillStyle"] = .string(newValue) } }
    public var strokeStyle: String { get { string("strokeStyle", "solid") } set { raw["strokeStyle"] = .string(newValue) } }
    public var strokeWidth: Double { get { number("strokeWidth", 2) } set { setNumber("strokeWidth", newValue) } }
    public var opacity: Double { get { number("opacity", 100) } set { setNumber("opacity", newValue) } }
    /// Excalidraw's roundness type (2 = proportional, 3 = adaptive), or nil for sharp corners.
    public var roundness: Int? {
        get { raw["roundness"]?.objectValue?["type"]?.intValue }
        set { raw["roundness"] = newValue.map { .object(["type": .int($0)]) } ?? .null }
    }

    // MARK: Text

    public var text: String { get { string("text", "") } set { raw["text"] = .string(newValue); raw["originalText"] = .string(newValue) } }
    public var fontSize: Double { get { number("fontSize", 20) } set { setNumber("fontSize", newValue) } }
    public var fontFamily: Int { get { raw["fontFamily"]?.intValue ?? 5 } set { raw["fontFamily"] = .int(newValue) } }
    public var textAlign: String { get { string("textAlign", "left") } set { raw["textAlign"] = .string(newValue) } }
    public var verticalAlign: String { get { string("verticalAlign", "top") } set { raw["verticalAlign"] = .string(newValue) } }
    public var lineHeight: Double { get { number("lineHeight", 1.25) } set { setNumber("lineHeight", newValue) } }
    public var containerID: String? { get { optionalString("containerId") } set { setOptional("containerId", newValue) } }

    // MARK: Relationships

    public var link: String? { get { optionalString("link") } set { setOptional("link", newValue) } }
    public var name: String? { get { optionalString("name") } set { setOptional("name", newValue) } }
    public var frameID: String? { get { optionalString("frameId") } set { setOptional("frameId", newValue) } }
    public var groupIDs: [String] {
        get { (raw["groupIds"]?.arrayValue ?? []).compactMap(\.stringValue) }
        set { raw["groupIds"] = .array(newValue.map(BoardValue.string)) }
    }
    public var startBinding: BoardBinding? { get { binding("startBinding") } set { setBinding("startBinding", newValue) } }
    public var endBinding: BoardBinding? { get { binding("endBinding") } set { setBinding("endBinding", newValue) } }
    public var boundElements: [BoardBoundRef] {
        get {
            (raw["boundElements"]?.arrayValue ?? []).compactMap { value in
                guard let object = value.objectValue, let id = object["id"]?.stringValue,
                      let type = object["type"]?.stringValue else { return nil }
                return BoardBoundRef(id: id, type: type)
            }
        }
        set {
            raw["boundElements"] = newValue.isEmpty ? .null
                : .array(newValue.map { .object(["id": .string($0.id), "type": .string($0.type)]) })
        }
    }
    public var customData: [String: BoardValue]? {
        get { raw["customData"]?.objectValue }
        set { raw["customData"] = newValue.map(BoardValue.object) }
    }

    // MARK: State

    public var isDeleted: Bool { get { raw["isDeleted"]?.boolValue ?? false } set { raw["isDeleted"] = .bool(newValue) } }
    public var isLocked: Bool { get { raw["locked"]?.boolValue ?? false } set { raw["locked"] = .bool(newValue) } }
    public var version: Int { raw["version"]?.intValue ?? 1 }
    public var versionNonce: Int { raw["versionNonce"]?.intValue ?? 0 }

    // MARK: Helpers

    private func number(_ key: String, _ fallback: Double) -> Double { raw[key]?.doubleValue ?? fallback }
    private mutating func setNumber(_ key: String, _ value: Double) { raw[key] = .numeric(value) }
    private func string(_ key: String, _ fallback: String) -> String { raw[key]?.stringValue ?? fallback }
    private func optionalString(_ key: String) -> String? { raw[key]?.stringValue }
    private mutating func setOptional(_ key: String, _ value: String?) { raw[key] = value.map(BoardValue.string) ?? .null }

    private func binding(_ key: String) -> BoardBinding? {
        guard let object = raw[key]?.objectValue, let id = object["elementId"]?.stringValue else { return nil }
        return BoardBinding(elementID: id, focus: object["focus"]?.doubleValue ?? 0, gap: object["gap"]?.doubleValue ?? 0)
    }

    private mutating func setBinding(_ key: String, _ value: BoardBinding?) {
        guard let value else { raw[key] = .null; return }
        var object = raw[key]?.objectValue ?? [:]
        object["elementId"] = .string(value.elementID)
        object["focus"] = .numeric(value.focus)
        object["gap"] = .numeric(value.gap)
        raw[key] = .object(object)
    }
}
```

- [ ] **Step 5: Run the tests**

Run: `cd apps/mac && swift test --filter BoardElementTests 2>&1 | tail -5`
Expected: all 9 tests pass.

- [ ] **Step 6: Commit**

```bash
git add apps/mac/Sources/OrionAppCore/Canvas apps/mac/Tests/OrionAppCoreTests/Canvas
git commit -m "Native Canvas: raw-backed board elements"
```

---

### Task 1.2: BoardDocument and bridge results

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/BoardDocument.swift`
- Create: `apps/mac/Sources/OrionAppCore/Canvas/BoardWire.swift`
- Create: `apps/mac/Tests/OrionAppCoreTests/Canvas/BoardFixtures.swift`
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/BoardDocumentTests.swift`

**Interfaces:**
- Consumes: `BoardElement`, `BoardValue` (1.1)
- Produces:
  - `public struct BoardScreen: Codable, Equatable, Sendable { var id: String; var rev: Int; var html: String; var snapshot: Bool? }`
  - `public enum BoardDocumentError: Error, Equatable, Sendable { case malformed, tooLarge, tooManyElements, tooManyScreens, screenTooLarge }`
  - `public struct BoardDocument: Equatable, Sendable` with `elements`, `screens`, `init(elements:screens:)`, `static func decode(_ data: Data) throws(BoardDocumentError) -> BoardDocument`, `func encoded() throws(BoardDocumentError) -> Data`, `func element(id:) -> BoardElement?`, `func index(of:) -> Int?`, constants `maxBytes`, `maxElements`, `maxScreens`, `maxScreenHTML`
  - `public enum BoardReadResult: Equatable, Sendable { case ok(revision: Int, document: BoardDocument), failed; static func parse(_ json: String) -> BoardReadResult }`
  - `public enum BoardSaveResult: Equatable, Sendable { case saved(revision: Int), conflict(revision: Int), failed; static func parse(_ json: String) -> BoardSaveResult }`
  - Test helper `enum BoardFixtures { static let webBoard: String }`

- [ ] **Step 1: Add the fixture (a board shaped like a real web save)**

```swift
// apps/mac/Tests/OrionAppCoreTests/Canvas/BoardFixtures.swift
enum BoardFixtures {
    /// Eight elements covering every kind Orion draws, Excalidraw's own keys
    /// ("index", "seed", "elbowed", "validated", "polygon"), and one unknown type with custom data.
    static let webBoard = #"""
    {"version":1,"elements":[
    {"id":"rect-1","type":"rectangle","x":100,"y":80,"width":240,"height":120,"angle":0,"strokeColor":"#1e1e1e","backgroundColor":"#a5d8ff","fillStyle":"solid","strokeWidth":2,"strokeStyle":"solid","roughness":1,"opacity":100,"groupIds":[],"frameId":null,"index":"a0","roundness":{"type":3},"seed":1968410350,"version":12,"versionNonce":361174001,"isDeleted":false,"boundElements":[{"id":"arrow-1","type":"arrow"},{"id":"text-1","type":"text"}],"updated":1733740000123,"link":null,"locked":false},
    {"id":"text-1","type":"text","x":150,"y":127.5,"width":140,"height":25,"angle":0,"strokeColor":"#1e1e1e","backgroundColor":"transparent","fillStyle":"solid","strokeWidth":2,"strokeStyle":"solid","roughness":1,"opacity":100,"groupIds":[],"frameId":null,"index":"a1","roundness":null,"seed":42,"version":4,"versionNonce":99,"isDeleted":false,"boundElements":null,"updated":1733740000124,"link":null,"locked":false,"text":"Sign in","fontSize":20,"fontFamily":5,"textAlign":"center","verticalAlign":"middle","containerId":"rect-1","originalText":"Sign in","autoResize":true,"lineHeight":1.25},
    {"id":"arrow-1","type":"arrow","x":340,"y":140,"width":160,"height":40.5,"angle":0,"strokeColor":"#1e1e1e","backgroundColor":"transparent","fillStyle":"solid","strokeWidth":2,"strokeStyle":"dashed","roughness":1,"opacity":100,"groupIds":["g1"],"frameId":null,"index":"a2","roundness":{"type":2},"seed":7,"version":3,"versionNonce":5,"isDeleted":false,"boundElements":null,"updated":1733740000125,"link":null,"locked":false,"points":[[0,0],[160,40.5]],"lastCommittedPoint":null,"startBinding":{"elementId":"rect-1","focus":0.1,"gap":4},"endBinding":null,"startArrowhead":null,"endArrowhead":"arrow","elbowed":false},
    {"id":"pen-1","type":"freedraw","x":600,"y":300,"width":30,"height":12,"angle":0.5,"strokeColor":"#e03131","backgroundColor":"transparent","fillStyle":"solid","strokeWidth":1,"strokeStyle":"solid","roughness":0,"opacity":80,"groupIds":["g1"],"frameId":"star-section-0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a","index":"a3","roundness":null,"seed":8,"version":2,"versionNonce":6,"isDeleted":false,"boundElements":null,"updated":1733740000126,"link":null,"locked":false,"points":[[0,0],[10,4],[30,12]],"pressures":[],"simulatePressure":true,"lastCommittedPoint":null},
    {"id":"star-section-0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a","type":"frame","x":560,"y":200,"width":960,"height":640,"angle":0,"strokeColor":"#bbb","backgroundColor":"transparent","fillStyle":"solid","strokeWidth":2,"strokeStyle":"solid","roughness":0,"opacity":100,"groupIds":[],"frameId":null,"index":"a4","roundness":null,"seed":9,"version":1,"versionNonce":7,"isDeleted":false,"boundElements":null,"updated":1733740000127,"link":null,"locked":false,"name":"Login flow"},
    {"id":"frame-5d1c","type":"embeddable","x":-600,"y":0,"width":390,"height":844,"angle":0,"strokeColor":"transparent","backgroundColor":"transparent","fillStyle":"solid","strokeWidth":2,"strokeStyle":"solid","roughness":1,"opacity":100,"groupIds":[],"frameId":null,"index":"a5","roundness":null,"seed":10,"version":1,"versionNonce":8,"isDeleted":false,"boundElements":null,"updated":1733740000128,"link":"orion-screen://ds-1f2e3d4c-5b6a-4789-8abc-def012345678","locked":false,"validated":true},
    {"id":"magic-1","type":"magicframe","x":0,"y":1000,"width":300,"height":200,"angle":0,"strokeColor":"#bbb","backgroundColor":"transparent","fillStyle":"solid","strokeWidth":2,"strokeStyle":"solid","roughness":0,"opacity":100,"groupIds":[],"frameId":null,"index":"a6","roundness":null,"seed":11,"version":1,"versionNonce":9,"isDeleted":false,"boundElements":null,"updated":1733740000129,"link":null,"locked":false,"name":null,"customData":{"future":{"nested":[1,2.5,"x",null,true]}}},
    {"id":"tri-1","type":"line","x":0,"y":520,"width":120,"height":120,"angle":0,"strokeColor":"#1e1e1e","backgroundColor":"#ffc9c9","fillStyle":"solid","strokeWidth":2,"strokeStyle":"solid","roughness":0,"opacity":100,"groupIds":[],"frameId":null,"index":"a7","roundness":null,"seed":12,"version":1,"versionNonce":10,"isDeleted":false,"boundElements":null,"updated":1733740000130,"link":null,"locked":false,"points":[[0,0],[60,-120],[120,0],[0,0]],"lastCommittedPoint":null,"startBinding":null,"endBinding":null,"startArrowhead":null,"endArrowhead":null,"polygon":true}
    ],"screens":[{"id":"legacy-home","rev":3,"html":"<!doctype html><title>Home</title><h1>Hi</h1>"}]}
    """#
}
```

- [ ] **Step 2: Write the failing tests**

```swift
// apps/mac/Tests/OrionAppCoreTests/Canvas/BoardDocumentTests.swift
import Foundation
import Testing
@testable import OrionAppCore

struct BoardDocumentTests {
    private func fixture() throws -> BoardDocument {
        try BoardDocument.decode(Data(BoardFixtures.webBoard.utf8))
    }

    @Test func decodesTheWebBoard() throws {
        let board = try fixture()
        #expect(board.elements.count == 8)
        #expect(board.screens == [BoardScreen(id: "legacy-home", rev: 3, html: "<!doctype html><title>Home</title><h1>Hi</h1>", snapshot: nil)])
        #expect(board.element(id: "magic-1")?.kind == .other("magicframe"))
        #expect(board.index(of: "pen-1") == 3)
    }

    @Test func roundTripKeepsEveryKey() throws {
        let board = try fixture()
        let again = try BoardDocument.decode(try board.encoded())
        #expect(again == board)
        let original = try JSONDecoder().decode([String: BoardValue].self, from: Data(BoardFixtures.webBoard.utf8))
        let written = try JSONDecoder().decode([String: BoardValue].self, from: try board.encoded())
        #expect(written == original)
    }

    @Test func encodingDropsDeletedElements() throws {
        var board = try fixture()
        board.elements[0].isDeleted = true
        let again = try BoardDocument.decode(try board.encoded())
        #expect(again.elements.count == 7)
        #expect(again.element(id: "rect-1") == nil)
    }

    @Test func rejectsWrongVersionAndBadScreens() {
        #expect(throws: BoardDocumentError.malformed) {
            try BoardDocument.decode(Data(#"{"version":2,"elements":[],"screens":[]}"#.utf8))
        }
        #expect(throws: BoardDocumentError.malformed) {
            try BoardDocument.decode(Data(#"{"version":1,"elements":[],"screens":[{"id":"Bad Id","rev":1,"html":""}]}"#.utf8))
        }
        #expect(throws: BoardDocumentError.malformed) { try BoardDocument.decode(Data("nope".utf8)) }
    }

    @Test func enforcesLimits() throws {
        let many = (0...BoardDocument.maxElements).map { BoardElement(id: "e\($0)", type: "rectangle", fields: [:]) }
        #expect(throws: BoardDocumentError.tooManyElements) { try BoardDocument(elements: many).encoded() }
        let big = BoardScreen(id: "big", rev: 1, html: String(repeating: "a", count: BoardDocument.maxScreenHTML + 1), snapshot: nil)
        #expect(throws: BoardDocumentError.screenTooLarge) { try BoardDocument(screens: [big]).encoded() }
        let heavy = (0..<30).map { index in
            BoardElement(id: "h\(index)", type: "text", fields: ["text": .string(String(repeating: "x", count: 150_000))])
        }
        #expect(throws: BoardDocumentError.tooLarge) { try BoardDocument(elements: heavy).encoded() }
    }

    @Test func measuresTheLimitTheWayTheWebDoes() throws {
        // 2.1M "é" is 4.2 MB of UTF-8 but 2.1M JavaScript characters, which the web accepts.
        let accented = BoardElement(id: "t", type: "text", fields: ["text": .string(String(repeating: "é", count: 2_100_000))])
        let data = try BoardDocument(elements: [accented]).encoded()
        #expect(data.count > BoardDocument.maxBytes)
        #expect(try BoardDocument.decode(data).elements.count == 1)
    }

    @Test func parsesReadResults() throws {
        let ok = BoardReadResult.parse(#"{"status":"ok","revision":7,"elements":[{"id":"a","type":"rectangle"}],"screens":[]}"#)
        #expect(ok == .ok(revision: 7, document: BoardDocument(elements: [BoardElement(id: "a", type: "rectangle", fields: [:])])))
        #expect(BoardReadResult.parse(#"{"status":"ok","revision":0,"elements":[],"screens":[]}"#) == .ok(revision: 0, document: BoardDocument()))
        #expect(BoardReadResult.parse(#"{"status":"error"}"#) == .failed)
        #expect(BoardReadResult.parse("garbage") == .failed)
    }

    @Test func parsesSaveResults() {
        #expect(BoardSaveResult.parse(#"{"status":"saved","revision":8}"#) == .saved(revision: 8))
        #expect(BoardSaveResult.parse(#"{"status":"conflict","revision":9}"#) == .conflict(revision: 9))
        #expect(BoardSaveResult.parse(#"{"status":"error"}"#) == .failed)
        #expect(BoardSaveResult.parse("") == .failed)
    }
}
```

- [ ] **Step 3: Run to confirm failure**

Run: `cd apps/mac && swift test --filter BoardDocumentTests 2>&1 | tail -5`
Expected: compile errors (`cannot find 'BoardDocument'`).

- [ ] **Step 4: Write `BoardDocument.swift`**

```swift
import Foundation

public struct BoardScreen: Codable, Equatable, Sendable {
    public var id: String
    public var rev: Int
    public var html: String
    public var snapshot: Bool?
    public init(id: String, rev: Int, html: String, snapshot: Bool? = nil) {
        self.id = id; self.rev = rev; self.html = html; self.snapshot = snapshot
    }
}

public enum BoardDocumentError: Error, Equatable, Sendable {
    case malformed, tooLarge, tooManyElements, tooManyScreens, screenTooLarge
}

/// The whole board as the web stores it in `room_excalidraw_boards.document`.
public struct BoardDocument: Equatable, Sendable {
    public static let maxBytes = 4_000_000
    public static let maxElements = 5000
    public static let maxScreens = 200
    public static let maxScreenHTML = 200_000

    public var elements: [BoardElement]
    public var screens: [BoardScreen]

    public init(elements: [BoardElement] = [], screens: [BoardScreen] = []) {
        self.elements = elements
        self.screens = screens
    }

    private struct Wire: Codable {
        let version: Int
        let elements: [BoardElement]
        let screens: [BoardScreen]
    }

    static func isValidScreenID(_ id: String) -> Bool {
        id.range(of: #"^[a-z][a-z0-9_-]{0,63}$"#, options: .regularExpression) != nil
    }

    /// The web measures the 4 MB limit with JavaScript's `string.length` (UTF-16 units), not UTF-8
    /// bytes. Count the same way, or a board with accented or non-Latin text that the web saves
    /// happily would be "full" on the Mac.
    static func webLength(_ data: Data) -> Int { String(decoding: data, as: UTF8.self).utf16.count }

    public static func decode(_ data: Data) throws(BoardDocumentError) -> BoardDocument {
        guard webLength(data) <= maxBytes, let wire = try? JSONDecoder().decode(Wire.self, from: data), wire.version == 1 else {
            throw .malformed
        }
        return try validated(elements: wire.elements, screens: wire.screens)
    }

    static func validated(elements: [BoardElement], screens: [BoardScreen]) throws(BoardDocumentError) -> BoardDocument {
        guard elements.count <= maxElements, screens.count <= maxScreens,
              screens.allSatisfy({ isValidScreenID($0.id) && $0.rev >= 1 && $0.html.utf16.count <= maxScreenHTML }) else {
            throw .malformed
        }
        return BoardDocument(elements: elements, screens: screens)
    }

    /// The JSON the web's save accepts. Deleted elements are left out, as the web does.
    public func encoded() throws(BoardDocumentError) -> Data {
        let live = elements.filter { !$0.isDeleted }
        guard live.count <= Self.maxElements else { throw .tooManyElements }
        guard screens.count <= Self.maxScreens else { throw .tooManyScreens }
        guard screens.allSatisfy({ $0.html.utf16.count <= Self.maxScreenHTML }) else { throw .screenTooLarge }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(Wire(version: 1, elements: live, screens: screens)) else { throw .malformed }
        guard Self.webLength(data) <= Self.maxBytes else { throw .tooLarge }
        return data
    }

    public func element(id: String) -> BoardElement? { elements.first { $0.id == id } }
    public func index(of id: String) -> Int? { elements.firstIndex { $0.id == id } }
}
```

- [ ] **Step 5: Write `BoardWire.swift`**

```swift
import Foundation

/// What the page's `readBoard` handler answers (a JSON string).
public enum BoardReadResult: Equatable, Sendable {
    case ok(revision: Int, document: BoardDocument)
    case failed

    private struct Wire: Decodable {
        let status: String
        let revision: Int?
        let elements: [BoardElement]?
        let screens: [BoardScreen]?
    }

    public static func parse(_ json: String) -> BoardReadResult {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: Data(json.utf8)), wire.status == "ok",
              let revision = wire.revision, revision >= 0,
              let document = try? BoardDocument.validated(elements: wire.elements ?? [], screens: wire.screens ?? []) else {
            return .failed
        }
        return .ok(revision: revision, document: document)
    }
}

/// What the page's `saveBoard` handler answers (a JSON string).
public enum BoardSaveResult: Equatable, Sendable {
    case saved(revision: Int)
    case conflict(revision: Int)
    case failed

    private struct Wire: Decodable {
        let status: String
        let revision: Int?
    }

    public static func parse(_ json: String) -> BoardSaveResult {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: Data(json.utf8)) else { return .failed }
        switch (wire.status, wire.revision) {
        case ("saved", let revision?): return .saved(revision: revision)
        case ("conflict", let revision?): return .conflict(revision: revision)
        default: return .failed
        }
    }
}
```

- [ ] **Step 6: Run the tests**

Run: `cd apps/mac && swift test --filter BoardDocumentTests 2>&1 | tail -5`
Expected: 8 tests pass. If `roundTripKeepsEveryKey` fails on a number such as `127.5` vs `127.5`, check that `BoardValue` decodes `Int` before `Double` (Task 1.1). Don't loosen the test.

- [ ] **Step 7: Commit**

```bash
git add apps/mac/Sources/OrionAppCore/Canvas apps/mac/Tests/OrionAppCoreTests/Canvas
git commit -m "Native Canvas: board document, limits and bridge results"
```

---

### Task 1.3: BoardCamera

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/BoardCamera.swift`
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/BoardCameraTests.swift`

**Interfaces:**
- Produces: `public struct BoardCamera: Equatable, Sendable` with `scrollX`, `scrollY`, `zoom` (read-only), `init(scrollX:scrollY:zoom:)`, `static minZoom/maxZoom/zoomLadder`, `static func clamp(_:)`, `toView(_: CGPoint)`, `toScene(_: CGPoint)`, `toView(_: CGRect)`, `pan(by: CGSize)`, `setZoom(_:keeping:)`, `static nextZoom(after:zoomingIn:)`, `visibleSceneRect(viewSize:)`, `static fitting(_:in:padding:maxZoom:)`.

- [ ] **Step 1: Write the failing tests**

```swift
import CoreGraphics
import Testing
@testable import OrionAppCore

struct BoardCameraTests {
    @Test func convertsBothWays() {
        let camera = BoardCamera(scrollX: 10, scrollY: -20, zoom: 2)
        let view = camera.toView(CGPoint(x: 5, y: 30))
        #expect(view == CGPoint(x: 30, y: 20))
        #expect(camera.toScene(view) == CGPoint(x: 5, y: 30))
        #expect(camera.toView(CGRect(x: 0, y: 0, width: 10, height: 5)) == CGRect(x: 20, y: -40, width: 20, height: 10))
    }

    @Test func clampsZoom() {
        #expect(BoardCamera(zoom: 0.0001).zoom == 0.01)
        #expect(BoardCamera(zoom: 99).zoom == 30)
        #expect(BoardCamera(zoom: .nan).zoom == 1)
    }

    @Test func panMovesContentWithTheFingers() {
        var camera = BoardCamera(zoom: 2)
        camera.pan(by: CGSize(width: 20, height: -10))
        #expect(camera.toView(.zero) == CGPoint(x: 20, y: -10))
    }

    @Test func zoomKeepsTheAnchorStill() {
        var camera = BoardCamera(scrollX: 3, scrollY: 4, zoom: 1)
        let anchor = CGPoint(x: 200, y: 100)
        let before = camera.toScene(anchor)
        camera.setZoom(2.5, keeping: anchor)
        #expect(camera.zoom == 2.5)
        let after = camera.toScene(anchor)
        #expect(abs(after.x - before.x) < 1e-9 && abs(after.y - before.y) < 1e-9)
    }

    @Test func zoomLadderSteps() {
        #expect(BoardCamera.nextZoom(after: 1, zoomingIn: true) == 1.5)
        #expect(BoardCamera.nextZoom(after: 1, zoomingIn: false) == 0.75)
        #expect(BoardCamera.nextZoom(after: 30, zoomingIn: true) == 30)
        #expect(BoardCamera.nextZoom(after: 0.01, zoomingIn: false) == 0.01)
        #expect(BoardCamera.nextZoom(after: 1.2, zoomingIn: true) == 1.5)
    }

    @Test func fitsContentCentred() {
        let camera = BoardCamera.fitting(CGRect(x: 100, y: 100, width: 400, height: 200), in: CGSize(width: 1000, height: 600))
        #expect(camera.zoom == 1)
        let centre = camera.toView(CGPoint(x: 300, y: 200))
        #expect(centre == CGPoint(x: 500, y: 300))
        let small = BoardCamera.fitting(CGRect(x: 0, y: 0, width: 4000, height: 1000), in: CGSize(width: 1000, height: 600), padding: 50)
        #expect(small.zoom == 0.225)
    }

    @Test func visibleRect() {
        let camera = BoardCamera(scrollX: -100, scrollY: -50, zoom: 2)
        #expect(camera.visibleSceneRect(viewSize: CGSize(width: 800, height: 400)) == CGRect(x: 100, y: 50, width: 400, height: 200))
    }
}
```

- [ ] **Step 2: Run to confirm failure** — `cd apps/mac && swift test --filter BoardCameraTests 2>&1 | tail -5` → compile error.

- [ ] **Step 3: Implement**

```swift
import CoreGraphics

/// Where the board is looked at from. Same maths as Excalidraw's appState:
/// view = (scene + scroll) × zoom.
public struct BoardCamera: Equatable, Sendable {
    public static let minZoom = 0.01
    public static let maxZoom = 30.0
    public static let zoomLadder: [Double] = [0.01, 0.05, 0.1, 0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 8, 16, 30]

    public var scrollX: Double
    public var scrollY: Double
    public private(set) var zoom: Double

    public init(scrollX: Double = 0, scrollY: Double = 0, zoom: Double = 1) {
        self.scrollX = scrollX
        self.scrollY = scrollY
        self.zoom = Self.clamp(zoom)
    }

    public static func clamp(_ zoom: Double) -> Double {
        guard zoom.isFinite else { return 1 }
        return min(maxZoom, max(minZoom, zoom))
    }

    public func toView(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (Double(point.x) + scrollX) * zoom, y: (Double(point.y) + scrollY) * zoom)
    }

    public func toScene(_ point: CGPoint) -> CGPoint {
        CGPoint(x: Double(point.x) / zoom - scrollX, y: Double(point.y) / zoom - scrollY)
    }

    public func toView(_ rect: CGRect) -> CGRect {
        CGRect(origin: toView(rect.origin), size: CGSize(width: Double(rect.width) * zoom, height: Double(rect.height) * zoom))
    }

    /// Moves the board with the fingers: a positive delta moves content right/down.
    public mutating func pan(by delta: CGSize) {
        scrollX += Double(delta.width) / zoom
        scrollY += Double(delta.height) / zoom
    }

    /// Zooms so the scene point under `anchor` (view coordinates) stays under it.
    public mutating func setZoom(_ value: Double, keeping anchor: CGPoint) {
        let scene = toScene(anchor)
        zoom = Self.clamp(value)
        scrollX = Double(anchor.x) / zoom - Double(scene.x)
        scrollY = Double(anchor.y) / zoom - Double(scene.y)
    }

    public static func nextZoom(after current: Double, zoomingIn: Bool) -> Double {
        if zoomingIn { return zoomLadder.first { $0 > current + 1e-9 } ?? maxZoom }
        return zoomLadder.last { $0 < current - 1e-9 } ?? minZoom
    }

    public func visibleSceneRect(viewSize: CGSize) -> CGRect {
        CGRect(origin: toScene(.zero), size: CGSize(width: Double(viewSize.width) / zoom, height: Double(viewSize.height) / zoom))
    }

    /// A camera that shows `rect` centred, never zoomed in past `maxZoom`.
    public static func fitting(_ rect: CGRect, in viewSize: CGSize, padding: Double = 48, maxZoom limit: Double = 1) -> BoardCamera {
        let width = Double(viewSize.width) - 2 * padding
        let height = Double(viewSize.height) - 2 * padding
        guard width > 0, height > 0, !rect.isNull, !rect.isInfinite else { return BoardCamera() }
        let zoom = clamp(min(limit, width / max(Double(rect.width), 1), height / max(Double(rect.height), 1)))
        return BoardCamera(
            scrollX: Double(viewSize.width) / (2 * zoom) - Double(rect.midX),
            scrollY: Double(viewSize.height) / (2 * zoom) - Double(rect.midY),
            zoom: zoom
        )
    }
}
```

- [ ] **Step 4: Run** — `swift test --filter BoardCameraTests` → 7 pass.
- [ ] **Step 5: Commit** — `git commit -m "Native Canvas: camera"` (add the two files).

---

### Task 1.4: BoardGeometry

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/BoardGeometry.swift`
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/BoardGeometryTests.swift`

**Interfaces:**
- Consumes: `BoardElement`, `BoardElementKind`, `BoardPoint` (1.1)
- Produces: `public enum BoardGeometry` with `box(of:) -> CGRect`, `bounds(of:) -> CGRect`, `rotate(_:around:by:) -> CGPoint`, `distance(from:toSegment:_:) -> Double`, `contains(_:polygon:) -> Bool`, `isClosedLine(_:) -> Bool`, `hitTest(_:_:tolerance:) -> Bool`, `topmostHit(_:in:tolerance:) -> String?`, `ids(inside:of:) -> [String]`, `bounds(of elements: [BoardElement]) -> CGRect?`.

- [ ] **Step 1: Write the failing tests**

```swift
import CoreGraphics
import Testing
@testable import OrionAppCore

struct BoardGeometryTests {
    private func shape(_ type: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                       fill: String = "transparent", angle: Double = 0, points: [[Double]]? = nil, id: String = "s") -> BoardElement {
        var fields: [String: BoardValue] = [
            "x": .numeric(x), "y": .numeric(y), "width": .numeric(w), "height": .numeric(h),
            "backgroundColor": .string(fill), "angle": .numeric(angle), "strokeWidth": .int(2),
        ]
        if let points { fields["points"] = .array(points.map { .array($0.map(BoardValue.numeric)) }) }
        return BoardElement(id: id, type: type, fields: fields)
    }

    @Test func boxOfALineComesFromItsPoints() {
        let line = shape("line", 10, 20, 0, 0, points: [[0, 0], [30, -10], [50, 5]])
        #expect(BoardGeometry.box(of: line) == CGRect(x: 10, y: 10, width: 50, height: 15))
    }

    @Test func rotatedBoundsGrow() {
        let square = shape("rectangle", 0, 0, 100, 100, angle: .pi / 4)
        let bounds = BoardGeometry.bounds(of: square)
        #expect(abs(bounds.width - 141.421) < 0.01)
        #expect(abs(bounds.midX - 50) < 1e-9)
    }

    @Test func unfilledRectangleHitsOnlyNearItsEdge() {
        let rect = shape("rectangle", 0, 0, 100, 100)
        #expect(BoardGeometry.hitTest(CGPoint(x: 1, y: 50), rect, tolerance: 4))
        #expect(!BoardGeometry.hitTest(CGPoint(x: 50, y: 50), rect, tolerance: 4))
        let filled = shape("rectangle", 0, 0, 100, 100, fill: "#ff0000")
        #expect(BoardGeometry.hitTest(CGPoint(x: 50, y: 50), filled, tolerance: 4))
    }

    @Test func ellipseAndDiamond() {
        let ellipse = shape("ellipse", 0, 0, 200, 100, fill: "#000000")
        #expect(BoardGeometry.hitTest(CGPoint(x: 100, y: 50), ellipse, tolerance: 2))
        #expect(!BoardGeometry.hitTest(CGPoint(x: 5, y: 5), ellipse, tolerance: 2))
        let ring = shape("ellipse", 0, 0, 200, 100)
        #expect(BoardGeometry.hitTest(CGPoint(x: 200, y: 50), ring, tolerance: 2))
        #expect(!BoardGeometry.hitTest(CGPoint(x: 100, y: 50), ring, tolerance: 2))
        let diamond = shape("diamond", 0, 0, 100, 100, fill: "#000000")
        #expect(BoardGeometry.hitTest(CGPoint(x: 50, y: 50), diamond, tolerance: 1))
        #expect(!BoardGeometry.hitTest(CGPoint(x: 5, y: 5), diamond, tolerance: 1))
    }

    @Test func linesHitAlongTheirSegments() {
        let line = shape("arrow", 0, 0, 100, 0, points: [[0, 0], [100, 0]])
        #expect(BoardGeometry.hitTest(CGPoint(x: 50, y: 3), line, tolerance: 3))
        #expect(!BoardGeometry.hitTest(CGPoint(x: 50, y: 10), line, tolerance: 3))
        let triangle = shape("line", 0, 100, 100, 100, fill: "#00ff00", points: [[0, 0], [50, -100], [100, 0], [0, 0]])
        #expect(BoardGeometry.isClosedLine(triangle))
        #expect(BoardGeometry.hitTest(CGPoint(x: 50, y: 60), triangle, tolerance: 1))
    }

    @Test func framesHitOnTheBorderOrTheirLabel() {
        let frame = shape("frame", 0, 0, 400, 300)
        #expect(BoardGeometry.hitTest(CGPoint(x: 0, y: 150), frame, tolerance: 4))
        #expect(BoardGeometry.hitTest(CGPoint(x: 20, y: -10), frame, tolerance: 4))
        #expect(!BoardGeometry.hitTest(CGPoint(x: 200, y: 150), frame, tolerance: 4))
    }

    @Test func rotatedShapesHitInTheirOwnFrame() {
        let bar = shape("rectangle", 0, 45, 100, 10, fill: "#000000", angle: .pi / 2)
        #expect(BoardGeometry.hitTest(CGPoint(x: 50, y: 10), bar, tolerance: 0))
        #expect(!BoardGeometry.hitTest(CGPoint(x: 5, y: 50), bar, tolerance: 0))
    }

    @Test func topmostHitIsTheLastDrawn() {
        let below = shape("rectangle", 0, 0, 100, 100, fill: "#000000", id: "below")
        let above = shape("rectangle", 50, 50, 100, 100, fill: "#000000", id: "above")
        var deleted = shape("rectangle", 0, 0, 200, 200, fill: "#000000", id: "gone")
        deleted.isDeleted = true
        #expect(BoardGeometry.topmostHit(CGPoint(x: 60, y: 60), in: [below, above, deleted], tolerance: 2) == "above")
        #expect(BoardGeometry.topmostHit(CGPoint(x: 10, y: 10), in: [below, above], tolerance: 2) == "below")
        #expect(BoardGeometry.topmostHit(CGPoint(x: 500, y: 500), in: [below, above], tolerance: 2) == nil)
    }

    @Test func marqueeTakesWhollyInsideElements() {
        let a = shape("rectangle", 10, 10, 20, 20, id: "a")
        let b = shape("rectangle", 90, 90, 20, 20, id: "b")
        #expect(BoardGeometry.ids(inside: CGRect(x: 0, y: 0, width: 100, height: 100), of: [a, b]) == ["a"])
        #expect(BoardGeometry.bounds(of: [a, b]) == CGRect(x: 10, y: 10, width: 100, height: 100))
        #expect(BoardGeometry.bounds(of: []) == nil)
    }
}
```

- [ ] **Step 2: Run to confirm failure** — `swift test --filter BoardGeometryTests`.

- [ ] **Step 3: Implement**

```swift
import CoreGraphics
import Foundation

public enum BoardGeometry {
    /// The element's own (unrotated) box in scene units. Lines, arrows and pen strokes use their points.
    public static func box(of element: BoardElement) -> CGRect {
        switch element.kind {
        case .line, .arrow, .freedraw:
            let points = element.points
            guard let first = points.first else { return CGRect(x: element.x, y: element.y, width: 0, height: 0) }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for point in points {
                minX = min(minX, point.x); maxX = max(maxX, point.x)
                minY = min(minY, point.y); maxY = max(maxY, point.y)
            }
            return CGRect(x: element.x + minX, y: element.y + minY, width: maxX - minX, height: maxY - minY)
        default:
            return CGRect(x: element.x, y: element.y, width: element.width, height: element.height).standardized
        }
    }

    /// Axis-aligned bounds including rotation.
    public static func bounds(of element: BoardElement) -> CGRect {
        let box = box(of: element)
        guard element.angle != 0 else { return box }
        let centre = CGPoint(x: box.midX, y: box.midY)
        let corners = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                       CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
            .map { rotate($0, around: centre, by: element.angle) }
        let xs = corners.map(\.x), ys = corners.map(\.y)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 0, minY = ys.min() ?? 0, maxY = ys.max() ?? 0
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    public static func bounds(of elements: [BoardElement]) -> CGRect? {
        elements.filter { !$0.isDeleted }.map { bounds(of: $0) }.reduce(nil) { partial, next in partial?.union(next) ?? next }
    }

    public static func rotate(_ point: CGPoint, around centre: CGPoint, by angle: Double) -> CGPoint {
        let s = sin(angle), c = cos(angle)
        let dx = Double(point.x - centre.x), dy = Double(point.y - centre.y)
        return CGPoint(x: Double(centre.x) + dx * c - dy * s, y: Double(centre.y) + dx * s + dy * c)
    }

    public static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> Double {
        let abx = Double(b.x - a.x), aby = Double(b.y - a.y)
        let apx = Double(p.x - a.x), apy = Double(p.y - a.y)
        let lengthSquared = abx * abx + aby * aby
        let t = lengthSquared == 0 ? 0 : max(0, min(1, (apx * abx + apy * aby) / lengthSquared))
        let cx = Double(a.x) + t * abx - Double(p.x), cy = Double(a.y) + t * aby - Double(p.y)
        return (cx * cx + cy * cy).squareRoot()
    }

    public static func contains(_ p: CGPoint, polygon: [CGPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    /// A line whose last point returns to its first is a closed shape (Orion's triangle).
    public static func isClosedLine(_ element: BoardElement) -> Bool {
        let points = element.points
        guard element.kind == .line, points.count >= 3, let first = points.first, let last = points.last else { return false }
        return hypot(first.x - last.x, first.y - last.y) < 1
    }

    public static func hitTest(_ point: CGPoint, _ element: BoardElement, tolerance: Double) -> Bool {
        guard !element.isDeleted else { return false }
        let box = box(of: element)
        let p = element.angle == 0 ? point : rotate(point, around: CGPoint(x: box.midX, y: box.midY), by: -element.angle)
        let reach = tolerance + element.strokeWidth / 2
        let filled = element.backgroundColor != "transparent"
        switch element.kind {
        case .rectangle:
            if filled { return box.insetBy(dx: -reach, dy: -reach).contains(p) }
            return near(p, outline: corners(box), reach: reach)
        case .diamond:
            let outline = [CGPoint(x: box.midX, y: box.minY), CGPoint(x: box.maxX, y: box.midY),
                           CGPoint(x: box.midX, y: box.maxY), CGPoint(x: box.minX, y: box.midY)]
            return (filled && contains(p, polygon: outline)) || near(p, outline: outline, reach: reach)
        case .ellipse:
            let rx = max(Double(box.width) / 2, 0.5), ry = max(Double(box.height) / 2, 0.5)
            let nx = (Double(p.x) - Double(box.midX)) / rx, ny = (Double(p.y) - Double(box.midY)) / ry
            let r = (nx * nx + ny * ny).squareRoot()
            let slack = reach / min(rx, ry)
            return filled ? r <= 1 + slack : abs(r - 1) <= slack
        case .line, .arrow, .freedraw:
            let points = element.points.map { CGPoint(x: element.x + $0.x, y: element.y + $0.y) }
            guard let first = points.first else { return false }
            if points.count == 1 { return hypot(Double(p.x - first.x), Double(p.y - first.y)) <= reach }
            if filled, isClosedLine(element), contains(p, polygon: points) { return true }
            for index in 1..<points.count where distance(from: p, toSegment: points[index - 1], points[index]) <= reach {
                return true
            }
            return false
        case .frame:
            if near(p, outline: corners(box), reach: reach) { return true }
            let labelHeight = max(24, tolerance * 4)
            let label = CGRect(x: box.minX, y: box.minY - labelHeight, width: max(80, min(Double(box.width), 240)), height: labelHeight)
            return label.contains(p)
        default:
            return box.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
        }
    }

    /// The id of the last-drawn (topmost) element under `point`.
    public static func topmostHit(_ point: CGPoint, in elements: [BoardElement], tolerance: Double) -> String? {
        elements.last { hitTest(point, $0, tolerance: tolerance) }?.id
    }

    /// Ids of elements whose bounds sit wholly inside `rect`, in drawing order.
    public static func ids(inside rect: CGRect, of elements: [BoardElement]) -> [String] {
        let area = rect.standardized
        return elements.filter { !$0.isDeleted && area.contains(bounds(of: $0)) }.map(\.id)
    }

    private static func corners(_ box: CGRect) -> [CGPoint] {
        [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
         CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
    }

    private static func near(_ p: CGPoint, outline: [CGPoint], reach: Double) -> Bool {
        guard let last = outline.last else { return false }
        var previous = last
        for point in outline {
            if distance(from: p, toSegment: previous, point) <= reach { return true }
            previous = point
        }
        return false
    }
}
```

- [ ] **Step 4: Run** — 9 tests pass.
- [ ] **Step 5: Commit** — `git commit -m "Native Canvas: geometry and hit testing"`.

---

### Task 1.5: Tools, style, ids and the element factory

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/BoardTool.swift`, `BoardStyle.swift`, `BoardIDs.swift`, `BoardFactory.swift`
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/BoardFactoryTests.swift`

**Interfaces:**
- Consumes: `BoardElement`, `BoardValue`, `BoardGeometry.isClosedLine` (1.1, 1.4)
- Produces:
  - `public enum BoardTool: String, CaseIterable, Sendable { select, hand, frame, pen, rectangle, ellipse, triangle, diamond, line, arrow, text, image, eraser }` with `label: String`, `shortcut: String`, `static func forShortcut(_ key: String) -> BoardTool?`, `isShape: Bool`, `static shapeTools: [BoardTool]`
  - `public struct BoardStyle: Equatable, Sendable { strokeColor, backgroundColor, strokeWidth, strokeStyle, opacity, rounded, fontSize }`
  - `public enum BoardStyleChange: Equatable, Sendable { fill(String?), stroke(String), strokeWidth(Double), strokeStyle(String), rounded(Bool), opacity(Double), fontSize(Double) }`
  - `public struct BoardControls: Equatable, Sendable { panel, fill, stroke, thickness, style, corners, opacity, fontSize: Bool; static func applicable(to: BoardElement) -> BoardControls }`
  - `public struct BoardIDs: Sendable { makeID, makeNonce, nowMilliseconds; static let live; static func counting(now: Double) -> BoardIDs }`
  - `public enum BoardFactory` with `defaultSize`, `shape(_:rect:style:ids:)`, `triangle(rect:style:ids:)`, `linear(_:from:to:style:ids:)`, `freedraw(points:style:ids:)`, `text(_:at:size:style:ids:)`, `frame(rect:name:ids:)`, `image(libraryItemID:rect:ids:)`, `screenFrame(screenID:rect:ids:)`, `static let screenLinkPrefix = "orion-screen://"`, `static func screenID(fromLink:) -> String?`

- [ ] **Step 1: Write the failing tests**

```swift
import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct BoardFactoryTests {
    private let ids = BoardIDs.counting(now: 1_700_000_000_000)

    @Test func toolsMatchTheWebDock() {
        #expect(BoardTool.allCases.map(\.shortcut) == ["V", "H", "F", "P", "R", "O", "Y", "D", "L", "A", "T", "9", "E"])
        #expect(BoardTool.forShortcut("r") == .rectangle)
        #expect(BoardTool.forShortcut("y") == .triangle)
        #expect(BoardTool.forShortcut("z") == nil)
        #expect(BoardTool.shapeTools == [.rectangle, .ellipse, .triangle, .diamond, .line, .arrow])
    }

    @Test func countingIdsAreDeterministic() {
        let ids = BoardIDs.counting(now: 5)
        #expect(ids.makeID() == "id-1")
        #expect(ids.makeID() == "id-2")
        #expect(ids.makeNonce() == 1)
        #expect(ids.nowMilliseconds() == 5)
    }

    @Test func rectangleHasEveryExcalidrawBaseField() {
        let e = BoardFactory.shape(.rectangle, rect: CGRect(x: 30, y: 40, width: -20, height: 10), style: BoardStyle(), ids: ids)
        #expect(e.kind == .rectangle)
        #expect(e.x == 10 && e.y == 40 && e.width == 20 && e.height == 10)
        for key in ["angle", "strokeColor", "backgroundColor", "fillStyle", "strokeWidth", "strokeStyle", "roughness",
                    "opacity", "groupIds", "frameId", "roundness", "seed", "version", "versionNonce", "isDeleted",
                    "boundElements", "updated", "link", "locked"] {
            #expect(e[key] != nil, "missing \(key)")
        }
        #expect(e["roughness"] == .int(0))
        #expect(e.roundness == 3)
    }

    @Test func triangleIsAClosedLineAnchoredBottomLeft() {
        let e = BoardFactory.triangle(rect: CGRect(x: 0, y: 0, width: 120, height: 90), style: BoardStyle(), ids: ids)
        #expect(e.kind == .line)
        #expect(e.x == 0 && e.y == 90)
        #expect(e.points == [BoardPoint(x: 0, y: 0), BoardPoint(x: 60, y: -90), BoardPoint(x: 120, y: 0), BoardPoint(x: 0, y: 0)])
        #expect(BoardGeometry.isClosedLine(e))
        #expect(e["polygon"] == .bool(true))
    }

    @Test func arrowGoesFromTo() {
        let e = BoardFactory.linear(.arrow, from: CGPoint(x: 10, y: 10), to: CGPoint(x: -20, y: 50), style: BoardStyle(), ids: ids)
        #expect(e.x == 10 && e.y == 10)
        #expect(e.points == [BoardPoint(x: 0, y: 0), BoardPoint(x: -30, y: 40)])
        #expect(e.width == 30 && e.height == 40)
        #expect(e["endArrowhead"] == .string("arrow"))
        #expect(e["startArrowhead"] == .null)
    }

    @Test func penStrokeIsRelativeToItsFirstPoint() {
        let e = BoardFactory.freedraw(points: [CGPoint(x: 5, y: 5), CGPoint(x: 15, y: 0), CGPoint(x: 25, y: 10)], style: BoardStyle(), ids: ids)
        #expect(e.x == 5 && e.y == 5)
        #expect(e.points.last == BoardPoint(x: 20, y: 5))
        #expect(e.width == 20 && e.height == 10)
    }

    @Test func textImageFrameAndScreen() {
        let text = BoardFactory.text("Hello", at: CGPoint(x: 1, y: 2), size: CGSize(width: 50, height: 25), style: BoardStyle(), ids: ids)
        #expect(text.text == "Hello" && text["originalText"] == .string("Hello") && text.fontFamily == 5)
        let item = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF") ?? UUID()
        let image = BoardFactory.image(libraryItemID: item, rect: CGRect(x: 0, y: 0, width: 10, height: 10), ids: ids)
        #expect(image.customData?["orionLibraryItemId"] == .string("6f9619ff-8b86-d011-b42d-00c04fc964ff"))
        #expect(image["fileId"] == .string("6f9619ff-8b86-d011-b42d-00c04fc964ff"))
        #expect(image["status"] == .string("saved"))
        let frame = BoardFactory.frame(rect: CGRect(x: 0, y: 0, width: 960, height: 640), name: "Login", ids: ids)
        #expect(frame.kind == .frame && frame.name == "Login")
        let screen = BoardFactory.screenFrame(screenID: "ds-abc", rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
        #expect(screen.link == "orion-screen://ds-abc")
        #expect(BoardFactory.screenID(fromLink: screen.link) == "ds-abc")
        #expect(BoardFactory.screenID(fromLink: "https://x") == nil)
        #expect(BoardFactory.screenID(fromLink: "orion-screen://Bad") == nil)
    }

    @Test func controlsMatchTheWebPanel() {
        let rect = BoardFactory.shape(.rectangle, rect: .zero, style: BoardStyle(), ids: ids)
        #expect(BoardControls.applicable(to: rect) == BoardControls(panel: true, fill: true, stroke: true, thickness: true, style: true, corners: true, opacity: true, fontSize: false))
        let arrow = BoardFactory.linear(.arrow, from: .zero, to: CGPoint(x: 1, y: 1), style: BoardStyle(), ids: ids)
        #expect(BoardControls.applicable(to: arrow).fill == false)
        let triangle = BoardFactory.triangle(rect: CGRect(x: 0, y: 0, width: 9, height: 9), style: BoardStyle(), ids: ids)
        #expect(BoardControls.applicable(to: triangle).fill == true)
        let text = BoardFactory.text("a", at: .zero, size: .zero, style: BoardStyle(), ids: ids)
        #expect(BoardControls.applicable(to: text) == BoardControls(panel: true, fill: false, stroke: true, thickness: false, style: false, corners: false, opacity: true, fontSize: true))
        let frame = BoardFactory.frame(rect: .zero, name: "F", ids: ids)
        #expect(BoardControls.applicable(to: frame).panel == false)
    }
}
```

- [ ] **Step 2: Run to confirm failure.**

- [ ] **Step 3: Write `BoardTool.swift`**

```swift
/// The dock's tools, in dock order. Shortcuts match the web Canvas.
public enum BoardTool: String, CaseIterable, Sendable {
    case select, hand, frame, pen, rectangle, ellipse, triangle, diamond, line, arrow, text, image, eraser

    public var label: String {
        switch self {
        case .select: "Select"
        case .hand: "Hand"
        case .frame: "Frame"
        case .pen: "Pen"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        case .triangle: "Triangle"
        case .diamond: "Diamond"
        case .line: "Line"
        case .arrow: "Arrow"
        case .text: "Text"
        case .image: "Image"
        case .eraser: "Eraser"
        }
    }

    public var shortcut: String {
        switch self {
        case .select: "V"
        case .hand: "H"
        case .frame: "F"
        case .pen: "P"
        case .rectangle: "R"
        case .ellipse: "O"
        case .triangle: "Y"
        case .diamond: "D"
        case .line: "L"
        case .arrow: "A"
        case .text: "T"
        case .image: "9"
        case .eraser: "E"
        }
    }

    public static let shapeTools: [BoardTool] = [.rectangle, .ellipse, .triangle, .diamond, .line, .arrow]
    public var isShape: Bool { Self.shapeTools.contains(self) }

    public static func forShortcut(_ key: String) -> BoardTool? {
        allCases.first { $0.shortcut == key.uppercased() }
    }
}
```

- [ ] **Step 4: Write `BoardStyle.swift`**

```swift
/// The style new elements get; the shape panel edits it alongside the selection.
public struct BoardStyle: Equatable, Sendable {
    public var strokeColor = "#1e1e1e"
    public var backgroundColor = "transparent"
    public var strokeWidth = 2.0
    public var strokeStyle = "solid"
    public var opacity = 100.0
    public var rounded = true
    public var fontSize = 20.0
    public init() {}
}

public enum BoardStyleChange: Equatable, Sendable {
    /// nil means no fill ("transparent").
    case fill(String?)
    case stroke(String)
    /// Clamped to 1...8.
    case strokeWidth(Double)
    /// "solid", "dashed" or "dotted".
    case strokeStyle(String)
    case rounded(Bool)
    /// Clamped to 0...100.
    case opacity(Double)
    /// Clamped to 8...200. Text only.
    case fontSize(Double)
}

/// Which shape-panel controls do something for an element (port of the web's applicableControls).
public struct BoardControls: Equatable, Sendable {
    public var panel, fill, stroke, thickness, style, corners, opacity, fontSize: Bool

    public init(panel: Bool, fill: Bool, stroke: Bool, thickness: Bool, style: Bool, corners: Bool, opacity: Bool, fontSize: Bool) {
        self.panel = panel; self.fill = fill; self.stroke = stroke; self.thickness = thickness
        self.style = style; self.corners = corners; self.opacity = opacity; self.fontSize = fontSize
    }

    static let none = BoardControls(panel: false, fill: false, stroke: false, thickness: false, style: false, corners: false, opacity: false, fontSize: false)
    static let lineLike = BoardControls(panel: true, fill: false, stroke: true, thickness: true, style: true, corners: false, opacity: true, fontSize: false)

    public static func applicable(to element: BoardElement) -> BoardControls {
        var controls = lineLike
        switch element.kind {
        case .rectangle: controls.fill = true; controls.corners = true
        case .ellipse, .diamond, .freedraw: controls.fill = true
        case .line: controls.fill = BoardGeometry.isClosedLine(element)
        case .arrow: break
        case .text: return BoardControls(panel: true, fill: false, stroke: true, thickness: false, style: false, corners: false, opacity: true, fontSize: true)
        default: return none
        }
        return controls
    }
}
```

- [ ] **Step 5: Write `BoardIDs.swift`**

```swift
import Foundation
import Synchronization

/// Where new ids, nonces and timestamps come from. Tests use `counting`.
public struct BoardIDs: Sendable {
    public var makeID: @Sendable () -> String
    public var makeNonce: @Sendable () -> Int
    public var nowMilliseconds: @Sendable () -> Double

    public init(makeID: @escaping @Sendable () -> String, makeNonce: @escaping @Sendable () -> Int,
                nowMilliseconds: @escaping @Sendable () -> Double) {
        self.makeID = makeID; self.makeNonce = makeNonce; self.nowMilliseconds = nowMilliseconds
    }

    public static let live = BoardIDs(
        makeID: { UUID().uuidString.lowercased() },
        makeNonce: { Int.random(in: 1...Int(Int32.max)) },
        nowMilliseconds: { (Date().timeIntervalSince1970 * 1000).rounded() }
    )

    private final class Counter: Sendable {
        let ids = Mutex(0)
        let nonces = Mutex(0)
    }

    /// "id-1", "id-2", …; nonces 1, 2, …; a fixed clock.
    public static func counting(now: Double) -> BoardIDs {
        let counter = Counter()
        return BoardIDs(
            makeID: { "id-\(counter.ids.withLock { $0 += 1; return $0 })" },
            makeNonce: { counter.nonces.withLock { $0 += 1; return $0 } },
            nowMilliseconds: { now }
        )
    }
}
```

- [ ] **Step 6: Write `BoardFactory.swift`**

```swift
import CoreGraphics
import Foundation

/// New elements with every field Excalidraw expects, so the web opens them as its own.
public enum BoardFactory {
    public static let defaultSize = 120.0
    public static let screenLinkPrefix = "orion-screen://"

    public static func shape(_ kind: BoardElementKind, rect: CGRect, style: BoardStyle, ids: BoardIDs) -> BoardElement {
        var fields = base(rect: rect, style: style, ids: ids)
        if style.rounded {
            if kind == .rectangle { fields["roundness"] = .object(["type": .int(3)]) }
            if kind == .diamond { fields["roundness"] = .object(["type": .int(2)]) }
        }
        return BoardElement(id: ids.makeID(), type: kind.rawValue, fields: fields)
    }

    /// Orion's triangle: a closed line whose first point is its bottom-left corner.
    public static func triangle(rect: CGRect, style: BoardStyle, ids: BoardIDs) -> BoardElement {
        let r = rect.standardized
        var fields = base(rect: r, style: style, ids: ids)
        fields["y"] = .numeric(r.maxY)
        fields["points"] = points([CGPoint(x: 0, y: 0), CGPoint(x: r.width / 2, y: -r.height), CGPoint(x: r.width, y: 0), CGPoint(x: 0, y: 0)])
        fields.merge(linearExtras(arrow: false)) { _, new in new }
        fields["polygon"] = .bool(true)
        return BoardElement(id: ids.makeID(), type: "line", fields: fields)
    }

    public static func linear(_ kind: BoardElementKind, from: CGPoint, to: CGPoint, style: BoardStyle, ids: BoardIDs) -> BoardElement {
        var fields = base(rect: CGRect(x: from.x, y: from.y, width: 0, height: 0), style: style, ids: ids)
        fields["width"] = .numeric(abs(Double(to.x - from.x)))
        fields["height"] = .numeric(abs(Double(to.y - from.y)))
        fields["points"] = points([.zero, CGPoint(x: to.x - from.x, y: to.y - from.y)])
        fields.merge(linearExtras(arrow: kind == .arrow)) { _, new in new }
        return BoardElement(id: ids.makeID(), type: kind == .arrow ? "arrow" : "line", fields: fields)
    }

    public static func freedraw(points scenePoints: [CGPoint], style: BoardStyle, ids: BoardIDs) -> BoardElement {
        let origin = scenePoints.first ?? .zero
        let relative = scenePoints.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) }
        var fields = base(rect: CGRect(origin: origin, size: .zero), style: style, ids: ids)
        let xs = relative.map { Double($0.x) }, ys = relative.map { Double($0.y) }
        fields["width"] = .numeric((xs.max() ?? 0) - (xs.min() ?? 0))
        fields["height"] = .numeric((ys.max() ?? 0) - (ys.min() ?? 0))
        fields["points"] = points(relative)
        fields["pressures"] = .array([])
        fields["simulatePressure"] = .bool(true)
        fields["lastCommittedPoint"] = .null
        return BoardElement(id: ids.makeID(), type: "freedraw", fields: fields)
    }

    public static func text(_ string: String, at origin: CGPoint, size: CGSize, style: BoardStyle, ids: BoardIDs) -> BoardElement {
        var textStyle = style
        textStyle.backgroundColor = "transparent"
        var fields = base(rect: CGRect(origin: origin, size: size), style: textStyle, ids: ids)
        fields["text"] = .string(string)
        fields["originalText"] = .string(string)
        fields["fontSize"] = .numeric(style.fontSize)
        fields["fontFamily"] = .int(5)
        fields["textAlign"] = .string("left")
        fields["verticalAlign"] = .string("top")
        fields["containerId"] = .null
        fields["autoResize"] = .bool(true)
        fields["lineHeight"] = .number(1.25)
        return BoardElement(id: ids.makeID(), type: "text", fields: fields)
    }

    public static func frame(rect: CGRect, name: String, ids: BoardIDs) -> BoardElement {
        var style = BoardStyle()
        style.strokeColor = "#bbb"
        var fields = base(rect: rect, style: style, ids: ids)
        fields["name"] = .string(name)
        return BoardElement(id: ids.makeID(), type: "frame", fields: fields)
    }

    /// A picture saved in the Inspiration library. The web sees an image whose file it doesn't have.
    public static func image(libraryItemID: UUID, rect: CGRect, ids: BoardIDs) -> BoardElement {
        let id = libraryItemID.uuidString.lowercased()
        var fields = base(rect: rect, style: BoardStyle(), ids: ids)
        fields["fileId"] = .string(id)
        fields["status"] = .string("saved")
        fields["scale"] = .array([.int(1), .int(1)])
        fields["crop"] = .null
        fields["customData"] = .object(["orionLibraryItemId": .string(id)])
        return BoardElement(id: ids.makeID(), type: "image", fields: fields)
    }

    public static func screenFrame(screenID: String, rect: CGRect, ids: BoardIDs) -> BoardElement {
        var style = BoardStyle()
        style.strokeColor = "transparent"
        var fields = base(rect: rect, style: style, ids: ids)
        fields["link"] = .string(screenLinkPrefix + screenID)
        return BoardElement(id: "frame-\(ids.makeID())", type: "embeddable", fields: fields)
    }

    public static func screenID(fromLink link: String?) -> String? {
        guard let link, link.hasPrefix(screenLinkPrefix) else { return nil }
        let id = String(link.dropFirst(screenLinkPrefix.count))
        return BoardDocument.isValidScreenID(id) ? id : nil
    }

    // MARK: Pieces

    static func base(rect: CGRect, style: BoardStyle, ids: BoardIDs) -> [String: BoardValue] {
        let r = rect.standardized
        return [
            "x": .numeric(Double(r.minX)), "y": .numeric(Double(r.minY)),
            "width": .numeric(Double(r.width)), "height": .numeric(Double(r.height)),
            "angle": .int(0), "strokeColor": .string(style.strokeColor), "backgroundColor": .string(style.backgroundColor),
            "fillStyle": .string("solid"), "strokeWidth": .numeric(style.strokeWidth), "strokeStyle": .string(style.strokeStyle),
            "roughness": .int(0), "opacity": .numeric(style.opacity), "groupIds": .array([]), "frameId": .null,
            "roundness": .null, "seed": .int(ids.makeNonce()), "version": .int(1), "versionNonce": .int(ids.makeNonce()),
            "isDeleted": .bool(false), "boundElements": .null, "updated": .numeric(ids.nowMilliseconds()),
            "link": .null, "locked": .bool(false),
        ]
    }

    static func points(_ list: [CGPoint]) -> BoardValue {
        .array(list.map { .array([.numeric(Double($0.x)), .numeric(Double($0.y))]) })
    }

    static func linearExtras(arrow: Bool) -> [String: BoardValue] {
        var extras: [String: BoardValue] = [
            "lastCommittedPoint": .null, "startBinding": .null, "endBinding": .null,
            "startArrowhead": .null, "endArrowhead": arrow ? .string("arrow") : .null,
        ]
        if arrow { extras["elbowed"] = .bool(false) }
        return extras
    }
}
```

- [ ] **Step 7: Run** — `swift test --filter BoardFactoryTests` → 8 pass.
- [ ] **Step 8: Commit** — `git commit -m "Native Canvas: tools, style and element factory"`.

---

### Task 1.6: BoardEditing

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/BoardEditing.swift`
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/BoardEditingTests.swift`

**Interfaces:**
- Consumes: 1.1, 1.4, 1.5
- Produces (all `public static` on `public enum BoardEditing`, each taking `in elements: inout [BoardElement]` where it edits and `ids makers: BoardIDs` where it touches elements):
  - `expanded(_ ids: Set<String>, in: [BoardElement]) -> Set<String>`
  - `move(_:by: CGSize, in:ids:)`
  - `resize(_ id: String, to: CGRect, in:ids:)`
  - `delete(_:in:ids:)`
  - `duplicate(_:in:offset:ids:) -> Set<String>`
  - `bringToFront(_:in:)`, `sendToBack(_:in:)`
  - `apply(_ change: BoardStyleChange, to: Set<String>, in:ids:)`
  - `assignFrames(_:in:ids:)`
  - `normalizeLinear(_ element: inout BoardElement)`

- [ ] **Step 1: Write the failing tests**

```swift
import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct BoardEditingTests {
    private let ids = BoardIDs.counting(now: 9)

    private func board() throws -> [BoardElement] {
        try BoardDocument.decode(Data(BoardFixtures.webBoard.utf8)).elements
    }

    private func find(_ id: String, _ elements: [BoardElement]) throws -> BoardElement {
        try #require(elements.first { $0.id == id })
    }

    @Test func expandingTakesGroupsFrameChildrenAndLabels() throws {
        let elements = try board()
        #expect(BoardEditing.expanded(["arrow-1"], in: elements) == ["arrow-1", "pen-1"])
        #expect(BoardEditing.expanded(["star-section-0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a"], in: elements)
                == ["star-section-0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a", "pen-1"])
        #expect(BoardEditing.expanded(["rect-1"], in: elements) == ["rect-1", "text-1"])
    }

    @Test func movingCarriesLabelAndBendsBoundArrow() throws {
        var elements = try board()
        BoardEditing.move(["rect-1"], by: CGSize(width: 10, height: 5), in: &elements, ids: ids)
        let rect = try find("rect-1", elements)
        #expect(rect.x == 110 && rect.y == 85 && rect.version == 13)
        #expect(try find("text-1", elements).x == 160)
        let arrow = try find("arrow-1", elements)
        #expect(arrow.x == 350 && arrow.y == 145)
        #expect(arrow.points == [BoardPoint(x: 0, y: 0), BoardPoint(x: 150, y: 35.5)])
        #expect(arrow.width == 150 && arrow.height == 35.5)
        #expect(try find("magic-1", elements).version == 1)
    }

    @Test func resizeScalesLinesAndText() throws {
        var elements = try board()
        BoardEditing.resize("rect-1", to: CGRect(x: 0, y: 0, width: 100, height: 50), in: &elements, ids: ids)
        let rect = try find("rect-1", elements)
        #expect(rect.x == 0 && rect.width == 100 && rect.height == 50)
        BoardEditing.resize("tri-1", to: CGRect(x: 0, y: 400, width: 240, height: 60), in: &elements, ids: ids)
        let tri = try find("tri-1", elements)
        #expect(tri.x == 0 && tri.y == 460)
        #expect(tri.points == [BoardPoint(x: 0, y: 0), BoardPoint(x: 120, y: -60), BoardPoint(x: 240, y: 0), BoardPoint(x: 0, y: 0)])
        BoardEditing.resize("text-1", to: CGRect(x: 150, y: 127.5, width: 280, height: 50), in: &elements, ids: ids)
        #expect(try find("text-1", elements).fontSize == 40)
    }

    @Test func deleteTakesLabelsAndClearsReferences() throws {
        var elements = try board()
        BoardEditing.delete(["rect-1", "star-section-0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a"], in: &elements, ids: ids)
        #expect(!elements.contains { $0.id == "rect-1" || $0.id == "text-1" })
        #expect(try find("arrow-1", elements).startBinding == nil)
        #expect(try find("pen-1", elements).frameID == nil)
    }

    @Test func duplicateRemapsEverything() throws {
        var elements = try board()
        let copies = BoardEditing.duplicate(["rect-1"], in: &elements, ids: ids)
        #expect(copies.count == 1)
        let copyID = try #require(copies.first)
        let copy = try find(copyID, elements)
        #expect(copy.x == 116 && copy.y == 96)
        let label = try #require(elements.first { $0.containerID == copyID })
        #expect(label.text == "Sign in")
        #expect(copy.boundElements == [BoardBoundRef(id: label.id, type: "text")])
        #expect(elements.count == 10)
    }

    @Test func orderAndStyle() throws {
        var elements = try board()
        BoardEditing.bringToFront(["rect-1"], in: &elements)
        #expect(elements.last?.id == "rect-1")
        BoardEditing.sendToBack(["rect-1"], in: &elements)
        #expect(elements.first?.id == "rect-1")
        BoardEditing.apply(.fill("#ff0000"), to: ["rect-1", "arrow-1"], in: &elements, ids: ids)
        #expect(try find("rect-1", elements).backgroundColor == "#ff0000")
        #expect(try find("arrow-1", elements).backgroundColor == "transparent")
        BoardEditing.apply(.strokeWidth(40), to: ["rect-1"], in: &elements, ids: ids)
        #expect(try find("rect-1", elements).strokeWidth == 8)
        BoardEditing.apply(.rounded(false), to: ["rect-1"], in: &elements, ids: ids)
        #expect(try find("rect-1", elements).roundness == nil)
        BoardEditing.apply(.fontSize(4), to: ["text-1"], in: &elements, ids: ids)
        #expect(try find("text-1", elements).fontSize == 8)
    }

    @Test func framesAdoptWhatLandsInside() throws {
        var elements = try board()
        BoardEditing.assignFrames(["rect-1", "pen-1"], in: &elements, ids: ids)
        #expect(try find("rect-1", elements).frameID == nil)
        BoardEditing.move(["rect-1"], by: CGSize(width: 700, height: 300), in: &elements, ids: ids)
        BoardEditing.assignFrames(["rect-1"], in: &elements, ids: ids)
        #expect(try find("rect-1", elements).frameID == "star-section-0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a")
    }
}
```

Note: the fixture's `pen-1` has angle 0.5 but its centre is inside the Star frame, so it keeps its frame.

- [ ] **Step 2: Run to confirm failure.**

- [ ] **Step 3: Implement**

```swift
import CoreGraphics
import Foundation

public enum BoardEditing {
    /// The selection plus what travels with it: the rest of its groups, a frame's children, a shape's text label.
    public static func expanded(_ ids: Set<String>, in elements: [BoardElement]) -> Set<String> {
        var result = ids
        let groups = Set(elements.filter { ids.contains($0.id) }.flatMap(\.groupIDs))
        if !groups.isEmpty {
            for element in elements where !element.isDeleted && !groups.isDisjoint(with: element.groupIDs) { result.insert(element.id) }
        }
        let frames = Set(elements.filter { result.contains($0.id) && $0.kind == .frame }.map(\.id))
        for element in elements where !element.isDeleted {
            if let frame = element.frameID, frames.contains(frame) { result.insert(element.id) }
        }
        for element in elements where !element.isDeleted {
            if let container = element.containerID, result.contains(container) { result.insert(element.id) }
        }
        return result
    }

    public static func move(_ ids: Set<String>, by delta: CGSize, in elements: inout [BoardElement], ids makers: BoardIDs) {
        guard delta != .zero else { return }
        let dx = Double(delta.width), dy = Double(delta.height)
        let moving = expanded(ids, in: elements)
        for index in elements.indices where moving.contains(elements[index].id) {
            elements[index].x += dx
            elements[index].y += dy
            elements[index].touch(nowMilliseconds: makers.nowMilliseconds(), nonce: makers.makeNonce())
        }
        // An arrow that stays put but is tied to something that moved follows it at that end.
        for index in elements.indices where elements[index].kind == .arrow && !moving.contains(elements[index].id) {
            var arrow = elements[index]
            var changed = false
            if let start = arrow.startBinding, moving.contains(start.elementID) { moveEndpoint(&arrow, atStart: true, dx: dx, dy: dy); changed = true }
            if let end = arrow.endBinding, moving.contains(end.elementID) { moveEndpoint(&arrow, atStart: false, dx: dx, dy: dy); changed = true }
            if changed {
                arrow.touch(nowMilliseconds: makers.nowMilliseconds(), nonce: makers.makeNonce())
                elements[index] = arrow
            }
        }
    }

    /// Puts one element into `rect` (scene units, unrotated). Lines and pen strokes scale their points;
    /// text scales its font with the height.
    public static func resize(_ id: String, to rect: CGRect, in elements: inout [BoardElement], ids makers: BoardIDs) {
        guard let index = elements.firstIndex(where: { $0.id == id }) else { return }
        var element = elements[index]
        let target = rect.standardized
        let old = BoardGeometry.box(of: element)
        switch element.kind {
        case .line, .arrow, .freedraw:
            let sx = old.width > 0 ? Double(target.width / old.width) : 1
            let sy = old.height > 0 ? Double(target.height / old.height) : 1
            let mapped = element.points.map { point in
                BoardPoint(x: Double(target.minX) + (element.x + point.x - Double(old.minX)) * sx,
                           y: Double(target.minY) + (element.y + point.y - Double(old.minY)) * sy)
            }
            guard let first = mapped.first else { return }
            element.x = first.x
            element.y = first.y
            element.points = mapped.map { BoardPoint(x: $0.x - first.x, y: $0.y - first.y) }
            normalizeLinear(&element)
        case .text:
            if old.height > 0 { element.fontSize = min(200, max(8, element.fontSize * Double(target.height / old.height))) }
            fallthrough
        default:
            element.x = Double(target.minX)
            element.y = Double(target.minY)
            element.width = Double(target.width)
            element.height = Double(target.height)
        }
        element.touch(nowMilliseconds: makers.nowMilliseconds(), nonce: makers.makeNonce())
        elements[index] = element
    }

    /// Removes elements and their text labels. A deleted frame's children stay, outside any frame.
    public static func delete(_ ids: Set<String>, in elements: inout [BoardElement], ids makers: BoardIDs) {
        var gone = ids
        for element in elements { if let container = element.containerID, ids.contains(container) { gone.insert(element.id) } }
        elements.removeAll { gone.contains($0.id) }
        for index in elements.indices {
            var element = elements[index]
            var changed = false
            if let frame = element.frameID, gone.contains(frame) { element.frameID = nil; changed = true }
            if let start = element.startBinding, gone.contains(start.elementID) { element.startBinding = nil; changed = true }
            if let end = element.endBinding, gone.contains(end.elementID) { element.endBinding = nil; changed = true }
            let kept = element.boundElements.filter { !gone.contains($0.id) }
            if kept.count != element.boundElements.count { element.boundElements = kept; changed = true }
            if changed {
                element.touch(nowMilliseconds: makers.nowMilliseconds(), nonce: makers.makeNonce())
                elements[index] = element
            }
        }
    }

    /// Copies the selection (with its groups, frame children and labels) and returns the ids of the copies of `ids`.
    public static func duplicate(_ ids: Set<String>, in elements: inout [BoardElement],
                                 offset: CGSize = CGSize(width: 16, height: 16), ids makers: BoardIDs) -> Set<String> {
        let copying = expanded(ids, in: elements)
        var newID: [String: String] = [:]
        var newGroup: [String: String] = [:]
        for element in elements where copying.contains(element.id) {
            newID[element.id] = makers.makeID()
            for group in element.groupIDs where newGroup[group] == nil { newGroup[group] = makers.makeID() }
        }
        var copies: [BoardElement] = []
        for element in elements where copying.contains(element.id) {
            guard let id = newID[element.id] else { continue }
            var copy = element.copy(id: id)
            copy.x += Double(offset.width)
            copy.y += Double(offset.height)
            if let frame = copy.frameID { copy.frameID = newID[frame] ?? frame }
            if let container = copy.containerID { copy.containerID = newID[container] }
            copy.groupIDs = copy.groupIDs.map { newGroup[$0] ?? $0 }
            copy.startBinding = copy.startBinding.flatMap { binding in
                newID[binding.elementID].map { BoardBinding(elementID: $0, focus: binding.focus, gap: binding.gap) }
            }
            copy.endBinding = copy.endBinding.flatMap { binding in
                newID[binding.elementID].map { BoardBinding(elementID: $0, focus: binding.focus, gap: binding.gap) }
            }
            copy.boundElements = copy.boundElements.compactMap { ref in newID[ref.id].map { BoardBoundRef(id: $0, type: ref.type) } }
            copy.touch(nowMilliseconds: makers.nowMilliseconds(), nonce: makers.makeNonce())
            copies.append(copy)
        }
        elements.append(contentsOf: copies)
        return Set(ids.compactMap { newID[$0] })
    }

    public static func bringToFront(_ ids: Set<String>, in elements: inout [BoardElement]) {
        let moving = elements.filter { ids.contains($0.id) }
        elements.removeAll { ids.contains($0.id) }
        elements.append(contentsOf: moving)
    }

    public static func sendToBack(_ ids: Set<String>, in elements: inout [BoardElement]) {
        let moving = elements.filter { ids.contains($0.id) }
        elements.removeAll { ids.contains($0.id) }
        elements.insert(contentsOf: moving, at: 0)
    }

    public static func apply(_ change: BoardStyleChange, to ids: Set<String>, in elements: inout [BoardElement], ids makers: BoardIDs) {
        for index in elements.indices where ids.contains(elements[index].id) {
            var element = elements[index]
            let controls = BoardControls.applicable(to: element)
            switch change {
            case .fill(let colour):
                guard controls.fill else { continue }
                element.backgroundColor = colour ?? "transparent"
                if colour != nil { element.fillStyle = "solid" }
            case .stroke(let colour):
                guard controls.stroke else { continue }
                element.strokeColor = colour
            case .strokeWidth(let width):
                guard controls.thickness else { continue }
                element.strokeWidth = min(8, max(1, width))
            case .strokeStyle(let style):
                guard controls.style, ["solid", "dashed", "dotted"].contains(style) else { continue }
                element.strokeStyle = style
            case .rounded(let rounded):
                guard controls.corners else { continue }
                element.roundness = rounded ? 3 : nil
            case .opacity(let opacity):
                guard controls.opacity else { continue }
                element.opacity = min(100, max(0, opacity))
            case .fontSize(let size):
                guard controls.fontSize else { continue }
                element.fontSize = min(200, max(8, size))
            }
            element.touch(nowMilliseconds: makers.nowMilliseconds(), nonce: makers.makeNonce())
            elements[index] = element
        }
    }

    /// Puts each element of `ids` in the topmost frame its centre lands in, or takes it out of any frame.
    public static func assignFrames(_ ids: Set<String>, in elements: inout [BoardElement], ids makers: BoardIDs) {
        let frames = elements.filter { $0.kind == .frame && !$0.isDeleted }
        for index in elements.indices where ids.contains(elements[index].id) && elements[index].kind != .frame {
            let bounds = BoardGeometry.bounds(of: elements[index])
            let centre = CGPoint(x: bounds.midX, y: bounds.midY)
            let target = frames.last { BoardGeometry.box(of: $0).contains(centre) }?.id
            if elements[index].frameID != target {
                elements[index].frameID = target
                elements[index].touch(nowMilliseconds: makers.nowMilliseconds(), nonce: makers.makeNonce())
            }
        }
    }

    /// Sets width and height of a line, arrow or pen stroke from its points.
    public static func normalizeLinear(_ element: inout BoardElement) {
        let points = element.points
        guard !points.isEmpty else { return }
        let xs = points.map(\.x), ys = points.map(\.y)
        element.width = (xs.max() ?? 0) - (xs.min() ?? 0)
        element.height = (ys.max() ?? 0) - (ys.min() ?? 0)
    }

    private static func moveEndpoint(_ element: inout BoardElement, atStart: Bool, dx: Double, dy: Double) {
        var points = element.points
        guard points.count >= 2 else { return }
        if atStart {
            // Points are measured from the first one: move the element, pull the others back.
            element.x += dx
            element.y += dy
            for index in 1..<points.count { points[index].x -= dx; points[index].y -= dy }
        } else {
            points[points.count - 1].x += dx
            points[points.count - 1].y += dy
        }
        element.points = points
        normalizeLinear(&element)
    }
}
```

- [ ] **Step 4: Run** — `swift test --filter BoardEditingTests` → 7 pass.
- [ ] **Step 5: Commit** — `git commit -m "Native Canvas: board editing operations"`.

---

### Task 1.7: BoardHistory and BoardSyncPlan

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/BoardHistory.swift`, `BoardSyncPlan.swift`
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/BoardHistoryTests.swift`, `BoardSyncPlanTests.swift`

**Interfaces:**
- Consumes: `BoardElement` (1.1), `BoardSaveResult` (1.2)
- Produces:
  - `public struct BoardHistory: Equatable, Sendable` — `limit = 200`, `canUndo`, `canRedo`, `record(_ before: [BoardElement])`, `undo(current:) -> [BoardElement]?`, `redo(current:) -> [BoardElement]?`, `clear()`
  - `public struct BoardSyncPlan: Equatable, Sendable` — `debounce = 0.8`, `retryDelays = [2, 5, 15]`, `enum Phase { clean, dirty(since:), saving, retrying(at:attempt:), failed, conflict }`, `phase`, `revision`, `isBlocked`, `hasUnsavedChanges`, `edited(at:)`, `nextSaveTime() -> Double?`, `beginSave(at:force:) -> Int?`, `finish(_:at:)`, `retry(at:)`, `reset(revision:)`

- [ ] **Step 1: Write the failing tests**

```swift
// BoardHistoryTests.swift
import Testing
@testable import OrionAppCore

struct BoardHistoryTests {
    private func board(_ ids: String...) -> [BoardElement] { ids.map { BoardElement(id: $0, type: "rectangle", fields: [:]) } }

    @Test func undoAndRedo() {
        var history = BoardHistory()
        #expect(!history.canUndo)
        history.record(board("a"))
        #expect(history.undo(current: board("a", "b")) == board("a"))
        #expect(history.canRedo)
        #expect(history.redo(current: board("a")) == board("a", "b"))
        #expect(history.undo(current: board("a", "b")) == board("a"))
        #expect(history.undo(current: board("a")) == nil)
    }

    @Test func recordingClearsRedoAndCaps() {
        var history = BoardHistory()
        history.record(board("a"))
        _ = history.undo(current: board("b"))
        history.record(board("c"))
        #expect(!history.canRedo)
        for index in 0..<250 { history.record(board("x\(index)")) }
        var count = 0
        var current = board()
        while let previous = history.undo(current: current) { current = previous; count += 1 }
        #expect(count == BoardHistory.limit)
    }
}
```

```swift
// BoardSyncPlanTests.swift
import Testing
@testable import OrionAppCore

struct BoardSyncPlanTests {
    @Test func debouncesThenSaves() {
        var plan = BoardSyncPlan(revision: 3)
        #expect(plan.nextSaveTime() == nil)
        plan.edited(at: 10)
        plan.edited(at: 10.5)
        #expect(plan.nextSaveTime() == 11.3)
        #expect(plan.beginSave(at: 11) == nil)
        #expect(plan.beginSave(at: 11.3) == 3)
        #expect(plan.phase == .saving)
        plan.finish(.saved(revision: 4), at: 12)
        #expect(plan.phase == .clean && plan.revision == 4)
    }

    @Test func editsDuringASaveSaveAgain() {
        var plan = BoardSyncPlan(revision: 1)
        plan.edited(at: 0)
        #expect(plan.beginSave(at: 0, force: true) == 1)
        plan.edited(at: 0.2)
        plan.finish(.saved(revision: 2), at: 0.5)
        #expect(plan.phase == .dirty(since: 0.5))
    }

    @Test func retriesThenFails() {
        var plan = BoardSyncPlan(revision: 1)
        plan.edited(at: 0)
        _ = plan.beginSave(at: 1)
        plan.finish(.failed, at: 1)
        #expect(plan.phase == .retrying(at: 3, attempt: 1))
        _ = plan.beginSave(at: 3)
        plan.finish(.failed, at: 3)
        #expect(plan.phase == .retrying(at: 8, attempt: 2))
        _ = plan.beginSave(at: 8)
        plan.finish(.failed, at: 8)
        #expect(plan.phase == .retrying(at: 23, attempt: 3))
        _ = plan.beginSave(at: 23)
        plan.finish(.failed, at: 23)
        #expect(plan.phase == .failed)
        #expect(plan.nextSaveTime() == nil)
        plan.retry(at: 30)
        #expect(plan.beginSave(at: 30) == 1)
    }

    @Test func conflictBlocks() {
        var plan = BoardSyncPlan(revision: 1)
        plan.edited(at: 0)
        _ = plan.beginSave(at: 1)
        plan.finish(.conflict(revision: 5), at: 1)
        #expect(plan.isBlocked)
        plan.edited(at: 2)
        #expect(plan.nextSaveTime() == nil)
        plan.reset(revision: 5)
        #expect(plan.phase == .clean && plan.revision == 5 && !plan.isBlocked)
    }
}
```

- [ ] **Step 2: Run to confirm failure.**

- [ ] **Step 3: Write `BoardHistory.swift`**

```swift
/// Whole-board snapshots for undo and redo. Elements share storage until edited, so snapshots are cheap.
public struct BoardHistory: Equatable, Sendable {
    public static let limit = 200
    private var undoStack: [[BoardElement]] = []
    private var redoStack: [[BoardElement]] = []

    public init() {}

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Call with the board as it was before an edit.
    public mutating func record(_ before: [BoardElement]) {
        undoStack.append(before)
        if undoStack.count > Self.limit { undoStack.removeFirst(undoStack.count - Self.limit) }
        redoStack.removeAll()
    }

    public mutating func undo(current: [BoardElement]) -> [BoardElement]? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        return previous
    }

    public mutating func redo(current: [BoardElement]) -> [BoardElement]? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        return next
    }

    public mutating func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}
```

- [ ] **Step 4: Write `BoardSyncPlan.swift`**

```swift
/// When the board should be saved. Times are seconds on any steady clock.
public struct BoardSyncPlan: Equatable, Sendable {
    public static let debounce = 0.8
    public static let retryDelays: [Double] = [2, 5, 15]

    public enum Phase: Equatable, Sendable {
        case clean
        case dirty(since: Double)
        case saving
        case retrying(at: Double, attempt: Int)
        case failed
        case conflict
    }

    public private(set) var phase: Phase = .clean
    public private(set) var revision: Int
    private var editedWhileSaving = false
    private var attempt = 0

    public init(revision: Int) { self.revision = revision }

    public var isBlocked: Bool { phase == .conflict }
    public var hasUnsavedChanges: Bool { phase != .clean }

    public mutating func edited(at now: Double) {
        switch phase {
        case .clean, .dirty: phase = .dirty(since: now)
        case .saving: editedWhileSaving = true
        case .retrying, .failed, .conflict: break // a retry sends the whole board, this edit included
        }
    }

    public func nextSaveTime() -> Double? {
        switch phase {
        case .dirty(let since): since + Self.debounce
        case .retrying(let at, _): at
        default: nil
        }
    }

    /// Starts a save if one is due (or `force`), returning the revision the save must expect.
    public mutating func beginSave(at now: Double, force: Bool = false) -> Int? {
        guard let due = nextSaveTime(), force || now >= due else { return nil }
        phase = .saving
        editedWhileSaving = false
        return revision
    }

    public mutating func finish(_ result: BoardSaveResult, at now: Double) {
        guard phase == .saving else { return }
        switch result {
        case .saved(let next):
            revision = next
            attempt = 0
            phase = editedWhileSaving ? .dirty(since: now) : .clean
        case .conflict:
            phase = .conflict
        case .failed:
            attempt += 1
            phase = attempt <= Self.retryDelays.count ? .retrying(at: now + Self.retryDelays[attempt - 1], attempt: attempt) : .failed
        }
        editedWhileSaving = false
    }

    /// "Retry save" after the automatic retries ran out.
    public mutating func retry(at now: Double) {
        guard phase == .failed else { return }
        attempt = 0
        phase = .dirty(since: now - Self.debounce)
    }

    public mutating func reset(revision: Int) {
        self.revision = revision
        phase = .clean
        attempt = 0
        editedWhileSaving = false
    }
}
```

- [ ] **Step 5: Run** — both test suites pass (6 tests).
- [ ] **Step 6: Commit** — `git commit -m "Native Canvas: undo history and save planning"`.

---

### Task 1.8: Board bridge (web handlers + Swift BoardSource)

**Files:**
- Create: `apps/web/src/features/native/native-board-handlers.ts`
- Create: `apps/web/src/features/native/native-board-handlers.test.ts`
- Modify: `apps/web/src/features/native/bridge.ts` (add two optional members to `StreamHandlers`)
- Modify: `apps/web/src/features/native/native-stream-bridge.tsx` (spread the handlers into the `registerStreamHandler({...})` call near line 232)
- Modify: `apps/mac/Sources/Orion/Frame/FrameCommanding.swift` (protocol + default)
- Modify: `apps/mac/Sources/Orion/Window/WebViewController.swift` (implement `callString`)
- Create: `apps/mac/Sources/Orion/Canvas/FrameModel+Board.swift`
- Modify: `apps/mac/Tests/OrionTests/FrameModelTests.swift` (FakeFrameCommander gains `stringReplies`/`stringCalls`)
- Test: `apps/mac/Tests/OrionTests/Canvas/BoardSourceTests.swift` 

**Interfaces:**
- Consumes: `BoardReadResult`, `BoardSaveResult` (1.2); web `readRoomExcalidrawBoard`, `saveRoomExcalidrawBoard` (`apps/web/src/features/canvas-excalidraw/room-board-actions.ts`), `decodeBoard` (`board-persistence.ts`)
- Produces:
  - TS: `createBoardHandlers(roomId: string, deps: BoardHandlerDeps): { readBoard(input: unknown): Promise<string>; saveBoard(input: unknown): Promise<string> }`
  - Swift: `FrameCommanding.callString(_ functionBody: String, arguments: [String: any Sendable]) async -> String?`
  - Swift: `@MainActor protocol BoardSource: AnyObject { func readBoard(roomID: String) async -> BoardReadResult; func saveBoard(roomID: String, expectedRevision: Int, document: Data) async -> BoardSaveResult }`, and `extension FrameModel: BoardSource`

- [ ] **Step 1: Write the failing web test**

```ts
// apps/web/src/features/native/native-board-handlers.test.ts
import { describe, expect, it, vi } from "vitest";
import { createBoardHandlers } from "./native-board-handlers";

const ROOM = "6f9619ff-8b86-4011-b42d-00c04fc964ff";
const OTHER = "7f9619ff-8b86-4011-b42d-00c04fc964ff";

function deps() {
  return {
    read: vi.fn(async () => ({ status: "ok" as const, revision: 3, elements: [{ id: "a", type: "rectangle" }], screens: [] })),
    save: vi.fn(async () => ({ status: "saved" as const, revision: 4 })),
  };
}

describe("createBoardHandlers", () => {
  it("reads this room's board as JSON", async () => {
    const d = deps();
    const handlers = createBoardHandlers(ROOM, d);
    expect(JSON.parse(await handlers.readBoard({ roomId: ROOM }))).toEqual({
      status: "ok", revision: 3, elements: [{ id: "a", type: "rectangle" }], screens: [],
    });
    expect(d.read).toHaveBeenCalledWith(ROOM);
  });

  it("refuses another room and bad input", async () => {
    const d = deps();
    const handlers = createBoardHandlers(ROOM, d);
    expect(JSON.parse(await handlers.readBoard({ roomId: OTHER }))).toEqual({ status: "error" });
    expect(JSON.parse(await handlers.readBoard({ roomId: "nope" }))).toEqual({ status: "error" });
    expect(JSON.parse(await handlers.saveBoard({ roomId: ROOM, expectedRevision: -1, document: "{}" }))).toEqual({ status: "error" });
    expect(d.read).not.toHaveBeenCalled();
    expect(d.save).not.toHaveBeenCalled();
  });

  it("saves a valid document with the expected revision", async () => {
    const d = deps();
    const handlers = createBoardHandlers(ROOM, d);
    const document = JSON.stringify({ version: 1, elements: [{ id: "a", type: "rectangle", x: 1 }], screens: [] });
    expect(JSON.parse(await handlers.saveBoard({ roomId: ROOM, expectedRevision: 3, document }))).toEqual({ status: "saved", revision: 4 });
    expect(d.save).toHaveBeenCalledWith(ROOM, 3, [{ id: "a", type: "rectangle", x: 1 }], []);
  });

  it("rejects a document the web couldn't load", async () => {
    const d = deps();
    const handlers = createBoardHandlers(ROOM, d);
    const document = JSON.stringify({ version: 2, elements: [], screens: [] });
    expect(JSON.parse(await handlers.saveBoard({ roomId: ROOM, expectedRevision: 3, document }))).toEqual({ status: "error" });
    expect(d.save).not.toHaveBeenCalled();
  });

  it("turns a thrown server action into an error", async () => {
    const d = deps();
    d.read.mockRejectedValueOnce(new Error("offline"));
    expect(JSON.parse(await createBoardHandlers(ROOM, d).readBoard({ roomId: ROOM }))).toEqual({ status: "error" });
  });
});
```

- [ ] **Step 2: Run** — `pnpm --filter @meld/web test -- native-board-handlers` → FAIL (module not found).

- [ ] **Step 3: Implement the web handlers**

```ts
// apps/web/src/features/native/native-board-handlers.ts
import { z } from "zod";
import { decodeBoard, MAX_SAVED_BYTES } from "@/features/canvas-excalidraw/board-persistence";
import type { readRoomExcalidrawBoard, saveRoomExcalidrawBoard } from "@/features/canvas-excalidraw/room-board-actions";

// The Mac app's native Canvas reads and saves the same board the web Canvas
// does, through the same server actions. Answers are JSON strings so Swift
// decodes exactly what was sent.
export type BoardHandlerDeps = {
  read: typeof readRoomExcalidrawBoard;
  save: typeof saveRoomExcalidrawBoard;
};

const ReadInput = z.object({ roomId: z.string().uuid() }).strict();
const SaveInput = z.object({
  roomId: z.string().uuid(),
  expectedRevision: z.number().int().min(0),
  document: z.string().max(MAX_SAVED_BYTES),
}).strict();
const ERROR = JSON.stringify({ status: "error" });

export function createBoardHandlers(roomId: string, deps: BoardHandlerDeps) {
  return {
    async readBoard(input: unknown): Promise<string> {
      const parsed = ReadInput.safeParse(input);
      if (!parsed.success || parsed.data.roomId !== roomId) return ERROR;
      try {
        return JSON.stringify(await deps.read(roomId));
      } catch {
        return ERROR;
      }
    },
    async saveBoard(input: unknown): Promise<string> {
      const parsed = SaveInput.safeParse(input);
      if (!parsed.success || parsed.data.roomId !== roomId) return ERROR;
      const board = decodeBoard(parsed.data.document);
      if (!board) return ERROR;
      try {
        return JSON.stringify(await deps.save(roomId, parsed.data.expectedRevision, board.elements, board.screens));
      } catch {
        return ERROR;
      }
    },
  };
}
```

In `bridge.ts`, add to `StreamHandlers` (after `startDrawing?`):

```ts
  readBoard?: (input: { roomId: string }) => Promise<string>;
  saveBoard?: (input: { roomId: string; expectedRevision: number; document: string }) => Promise<string>;
```

In `native-stream-bridge.tsx`, import at the top:

```ts
import { createBoardHandlers } from "./native-board-handlers";
import { readRoomExcalidrawBoard, saveRoomExcalidrawBoard } from "@/features/canvas-excalidraw/room-board-actions";
```

and make the first line inside `registerStreamHandler({` :

```ts
      ...createBoardHandlers(roomId, { read: readRoomExcalidrawBoard, save: saveRoomExcalidrawBoard }),
```

- [ ] **Step 4: Run web checks** — `pnpm --filter @meld/web test -- native-board-handlers` (5 pass), `pnpm --filter @meld/web test -- native-stream-bridge` (still passes), `pnpm --filter @meld/web typecheck` (clean).

- [ ] **Step 5: Write the failing Swift test**

First extend `FakeFrameCommander` in `apps/mac/Tests/OrionTests/FrameModelTests.swift` (inside the class, after `callWalyDesign`):

```swift
    var stringReplies: [String?] = []
    var stringCalls: [(body: String, arguments: [String: any Sendable])] = []
    func callString(_ functionBody: String, arguments: [String: any Sendable]) async -> String? {
        stringCalls.append((functionBody, arguments))
        return stringReplies.isEmpty ? nil : stringReplies.removeFirst()
    }
```

Then:

```swift
// apps/mac/Tests/OrionTests/Canvas/BoardSourceTests.swift
import Foundation
import OrionAppCore
import Testing
@testable import Orion

private let boardTestTabs = [FrameTab(id: "main", projectID: "p1", name: "Main", createdAt: "1")]

@MainActor
struct BoardSourceTests {
    private func frame() throws -> (FrameModel, FakeFrameCommander) {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(FrameSnapshot(workspaceID: "ws", path: "/ws/rooms/main",
                                   projects: [FrameProject(id: "p1", name: "Orion", icon: "rocket", color: "teal")],
                                   tabs: boardTestTabs, hasTasteUpdates: false))
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
        ])))
        return (frame, commander)
    }

    @Test func readsThroughTheStreamHandler() async throws {
        let (frame, commander) = try frame()
        commander.stringReplies = [#"{"status":"ok","revision":2,"elements":[],"screens":[]}"#]
        let result = await frame.readBoard(roomID: "main")
        #expect(result == .ok(revision: 2, document: BoardDocument()))
        #expect(commander.stringCalls.first?.body.contains("__orionStream?.readBoard") == true)
        #expect(commander.stringCalls.first?.arguments["roomId"] as? String == "main")
    }

    @Test func refusesAnotherRoom() async throws {
        let (frame, commander) = try frame()
        #expect(await frame.readBoard(roomID: "other") == .failed)
        #expect(await frame.saveBoard(roomID: "other", expectedRevision: 0, document: Data()) == .failed)
        #expect(commander.stringCalls.isEmpty)
    }

    @Test func savesTheDocumentAsText() async throws {
        let (frame, commander) = try frame()
        commander.stringReplies = [#"{"status":"saved","revision":3}"#]
        let result = await frame.saveBoard(roomID: "main", expectedRevision: 2, document: Data(#"{"version":1}"#.utf8))
        #expect(result == .saved(revision: 3))
        let arguments = try #require(commander.stringCalls.first?.arguments)
        #expect(arguments["expectedRevision"] as? Int == 2)
        #expect(arguments["document"] as? String == #"{"version":1}"#)
    }

    @Test func noReplyIsAFailure() async throws {
        let (frame, _) = try frame()
        #expect(await frame.readBoard(roomID: "main") == .failed)
    }
}
```

The room setup mirrors how `FrameModelTests.walyOpensCanvasAndReportsADrawingAfterItSaves` sets up a room. If `visibleStream` stays nil, compare against that test's setup line by line; don't change `FrameModel` to make the test pass.

- [ ] **Step 6: Run** — `cd apps/mac && swift test --filter BoardSourceTests` → compile failure.

- [ ] **Step 7: Implement Swift**

`FrameCommanding.swift`: add to the protocol

```swift
    /// Runs page code that answers with a string (used for JSON the app decodes itself).
    func callString(_ functionBody: String, arguments: [String: any Sendable]) async -> String?
```

and to the existing `extension FrameCommanding`:

```swift
    func callString(_ functionBody: String, arguments: [String: any Sendable]) async -> String? { nil }
```

`WebViewController.swift`, next to `callWalyDrawing`:

```swift
    func callString(_ functionBody: String, arguments: [String: any Sendable]) async -> String? {
        try? await webView.callAsyncJavaScript(functionBody, arguments: arguments, contentWorld: .page) as? String
    }
```

```swift
// apps/mac/Sources/Orion/Canvas/FrameModel+Board.swift
import Foundation
import OrionAppCore

/// Where a native board is read from and saved to.
@MainActor
protocol BoardSource: AnyObject {
    func readBoard(roomID: String) async -> BoardReadResult
    func saveBoard(roomID: String, expectedRevision: Int, document: Data) async -> BoardSaveResult
}

/// The page already open for this project does the reading and saving, through the
/// same server actions the web Canvas uses.
extension FrameModel: BoardSource {
    func readBoard(roomID: String) async -> BoardReadResult {
        guard visibleStream?.roomID == roomID, let commander else { return .failed }
        let reply = await commander.callString(
            "return await window.__orionStream?.readBoard?.({roomId}) ?? null;",
            arguments: ["roomId": roomID]
        )
        return reply.map(BoardReadResult.parse) ?? .failed
    }

    func saveBoard(roomID: String, expectedRevision: Int, document: Data) async -> BoardSaveResult {
        guard visibleStream?.roomID == roomID, let commander else { return .failed }
        let reply = await commander.callString(
            "return await window.__orionStream?.saveBoard?.({roomId, expectedRevision, document}) ?? null;",
            arguments: ["roomId": roomID, "expectedRevision": expectedRevision, "document": String(decoding: document, as: UTF8.self)]
        )
        return reply.map(BoardSaveResult.parse) ?? .failed
    }
}
```

- [ ] **Step 8: Run** — `cd apps/mac && swift build && swift test --filter BoardSourceTests` → 4 pass; `swift test 2>&1 | tail -3` → whole suite green.
- [ ] **Step 9: Commit** — `git commit -m "Native Canvas: read and save the board through the page"`.

---

### Task 1.9: BoardStore

**Files:**
- Create: `apps/mac/Sources/Orion/Canvas/BoardStore.swift`
- Test: `apps/mac/Tests/OrionTests/Canvas/BoardStoreTests.swift`

**Interfaces:**
- Consumes: everything from 1.1–1.8
- Produces: `@MainActor @Observable final class BoardStore` with:
  - `init(roomID: String, source: any BoardSource, ids: BoardIDs = .live, clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime })`
  - state: `roomID`, `load: Load` (`.loading/.ready/.failed`), `document`, `elements`, `camera`, `viewSize: CGSize`, `selection: Set<String>` (private(set)), `tool`, `style`, `marquee: CGRect?`, `editingTextID: String?`, `notice: String?` (private(set)), `history` (private(set)), `sync` (private(set)), `needsInitialFit` (private(set)), `canEdit`, `selectedElements: [BoardElement]`
  - methods: `open() async`, `didFit()`, `edit(_:)`, `beginChange()`, `applyLive(_:)`, `endChange()`, `cancelChange()`, `undo()`, `redo()`, `select(_:)`, `say(_:)`, `flushSave() async`, `retrySave()`, `reload() async`, `fitAll()`, `zoom(to:)`

- [ ] **Step 1: Write the failing tests**

```swift
import CoreGraphics
import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
final class FakeBoardSource: BoardSource {
    var readResult: BoardReadResult = .ok(revision: 1, document: BoardDocument())
    var saveResults: [BoardSaveResult] = []
    var saves: [(revision: Int, document: BoardDocument)] = []

    func readBoard(roomID: String) async -> BoardReadResult { readResult }

    func saveBoard(roomID: String, expectedRevision: Int, document: Data) async -> BoardSaveResult {
        if let decoded = try? BoardDocument.decode(document) { saves.append((expectedRevision, decoded)) }
        return saveResults.isEmpty ? .saved(revision: expectedRevision + 1) : saveResults.removeFirst()
    }
}

@MainActor
struct BoardStoreTests {
    /// BoardStore holds its source weakly (FrameModel owns the stores), so a test must keep its
    /// fake alive. `store(FakeBoardSource())` would free it at once: the board then "fails to load"
    /// and every edit is silently ignored.
    private let source = FakeBoardSource()

    private func rect(_ id: String) -> BoardElement {
        BoardElement(id: id, type: "rectangle", fields: ["x": .int(0), "y": .int(0), "width": .int(10), "height": .int(10)])
    }

    private func store(_ source: FakeBoardSource) -> BoardStore {
        BoardStore(roomID: "main", source: source, ids: .counting(now: 1), clock: { 100 })
    }

    @Test func opensAndAsksForAFit() async {
        let source = FakeBoardSource()
        source.readResult = .ok(revision: 4, document: BoardDocument(elements: [rect("a")]))
        let store = store(source)
        await store.open()
        #expect(store.load == .ready)
        #expect(store.elements.map(\.id) == ["a"])
        #expect(store.sync.revision == 4)
        #expect(store.needsInitialFit)
    }

    @Test func failedReadDrawsNothing() async {
        let source = FakeBoardSource()
        source.readResult = .failed
        let store = store(source)
        await store.open()
        #expect(store.load == .failed)
        store.edit { $0.append(rect("x")) }
        #expect(store.elements.isEmpty)
    }

    @Test func editRecordsHistoryAndSaves() async {
        let source = FakeBoardSource()
        let store = store(source)
        await store.open()
        store.edit { $0.append(rect("a")) }
        #expect(store.history.canUndo)
        await store.flushSave()
        #expect(source.saves.count == 1)
        #expect(source.saves.first?.revision == 1)
        #expect(store.sync.revision == 2)
        store.undo()
        #expect(store.elements.isEmpty)
        store.redo()
        #expect(store.elements.map(\.id) == ["a"])
    }

    @Test func aGestureIsOneUndoStep() async {
        let store = store(source)
        await store.open()
        #expect(store.load == .ready)
        store.beginChange()
        store.applyLive { $0.append(rect("a")) }
        store.applyLive { $0[0].x = 50 }
        store.endChange()
        store.undo()
        #expect(store.elements.isEmpty)
        #expect(!store.history.canUndo)
    }

    @Test func conflictStopsEditing() async {
        let source = FakeBoardSource()
        source.saveResults = [.conflict(revision: 9)]
        let store = store(source)
        await store.open()
        store.edit { $0.append(rect("a")) }
        await store.flushSave()
        #expect(store.sync.isBlocked)
        #expect(!store.canEdit)
        store.edit { $0.append(rect("b")) }
        #expect(store.elements.map(\.id) == ["a"])
        source.readResult = .ok(revision: 9, document: BoardDocument(elements: [rect("z")]))
        await store.reload()
        #expect(store.canEdit && store.elements.map(\.id) == ["z"])
    }

    @Test func boardOverTheLimitUndoesTheEdit() async {
        let store = store(source)
        await store.open()
        #expect(store.load == .ready)
        store.edit { elements in
            for index in 0..<30 {
                elements.append(BoardElement(id: "h\(index)", type: "text", fields: ["text": .string(String(repeating: "x", count: 150_000))]))
            }
        }
        await store.flushSave()
        #expect(store.elements.isEmpty)
        #expect(store.notice == "This Canvas is full. Remove something first.")
    }

    @Test func selectionDropsWhatUndoRemoves() async {
        let store = store(source)
        await store.open()
        #expect(store.load == .ready)
        store.edit { $0.append(rect("a")) }
        store.select(["a"])
        store.undo()
        #expect(store.selection.isEmpty)
    }
}
```

- [ ] **Step 2: Run to confirm failure.**

- [ ] **Step 3: Implement**

```swift
import CoreGraphics
import Foundation
import Observation
import OrionAppCore

/// One open board: its document, what's selected, the camera, undo, and saving.
@MainActor
@Observable
final class BoardStore {
    enum Load: Equatable { case loading, ready, failed }

    let roomID: String
    private(set) var load: Load = .loading
    private(set) var document = BoardDocument()
    var camera = BoardCamera()
    var viewSize: CGSize = .zero
    private(set) var selection: Set<String> = []
    var tool: BoardTool = .select
    var style = BoardStyle()
    /// The selection rectangle being dragged, in scene units.
    var marquee: CGRect?
    var editingTextID: String?
    private(set) var notice: String?
    private(set) var history = BoardHistory()
    private(set) var sync = BoardSyncPlan(revision: 0)
    /// True once after a load, so the view can fit the camera to the content.
    private(set) var needsInitialFit = false

    @ObservationIgnored let ids: BoardIDs
    /// Weak because FrameModel is the source and also owns its stores (Task 1.15). Callers keep
    /// the source alive; tests hold their fake in a stored property.
    @ObservationIgnored private weak var source: (any BoardSource)?
    @ObservationIgnored private let clock: () -> Double
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var changeStart: [BoardElement]?

    init(roomID: String, source: any BoardSource, ids: BoardIDs = .live,
         clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.roomID = roomID
        self.source = source
        self.ids = ids
        self.clock = clock
    }

    var elements: [BoardElement] { document.elements }
    var canEdit: Bool { load == .ready && !sync.isBlocked }
    var selectedElements: [BoardElement] { document.elements.filter { selection.contains($0.id) } }

    // MARK: Loading

    func open() async {
        saveTask?.cancel()
        load = .loading
        switch await source?.readBoard(roomID: roomID) ?? .failed {
        case .ok(let revision, let loaded):
            document = loaded
            sync.reset(revision: revision)
            history.clear()
            selection = []
            changeStart = nil
            load = .ready
            needsInitialFit = true
        case .failed:
            load = .failed
        }
    }

    func reload() async { await open() }
    func didFit() { needsInitialFit = false }

    // MARK: Editing

    /// One undoable change.
    func edit(_ change: (inout [BoardElement]) -> Void) {
        beginChange()
        applyLive(change)
        endChange()
    }

    /// Starts a change that may be applied many times (a drag) and is undone as one step.
    func beginChange() {
        guard canEdit, changeStart == nil else { return }
        changeStart = document.elements
    }

    func applyLive(_ change: (inout [BoardElement]) -> Void) {
        guard canEdit, changeStart != nil else { return }
        change(&document.elements)
    }

    func endChange() {
        guard let before = changeStart else { return }
        changeStart = nil
        guard before != document.elements else { return }
        history.record(before)
        markEdited()
    }

    func cancelChange() {
        if let before = changeStart { document.elements = before }
        changeStart = nil
    }

    func undo() {
        guard canEdit, changeStart == nil, let previous = history.undo(current: document.elements) else { return }
        document.elements = previous
        dropMissingSelection()
        markEdited()
    }

    func redo() {
        guard canEdit, changeStart == nil, let next = history.redo(current: document.elements) else { return }
        document.elements = next
        dropMissingSelection()
        markEdited()
    }

    func select(_ ids: Set<String>) { selection = ids }

    func say(_ text: String) {
        notice = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.notice == text else { return }
            self.notice = nil
        }
    }

    // MARK: Camera

    func fitAll() {
        guard viewSize.width > 0, let bounds = BoardGeometry.bounds(of: document.elements) else { return }
        camera = BoardCamera.fitting(bounds, in: viewSize)
    }

    func zoom(to value: Double) {
        camera.setZoom(value, keeping: CGPoint(x: viewSize.width / 2, y: viewSize.height / 2))
    }

    // MARK: Saving

    func flushSave() async {
        saveTask?.cancel()
        await saveIfDue(force: true)
    }

    func retrySave() {
        sync.retry(at: clock())
        scheduleSave()
    }

    private func markEdited() {
        sync.edited(at: clock())
        scheduleSave()
    }

    private func dropMissingSelection() {
        let present = Set(document.elements.map(\.id))
        selection = selection.intersection(present)
        if let editing = editingTextID, !present.contains(editing) { editingTextID = nil }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        guard let due = sync.nextSaveTime() else { return }
        let delay = max(0, due - clock())
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.saveIfDue(force: false)
        }
    }

    private func saveIfDue(force: Bool) async {
        guard let due = sync.nextSaveTime(), force || clock() >= due else { return }
        let data: Data
        do {
            data = try document.encoded()
        } catch {
            // Too big (or otherwise unsavable): take the last edit back and tell the person.
            if let previous = history.undo(current: document.elements) {
                document.elements = previous
                dropMissingSelection()
            }
            say("This Canvas is full. Remove something first.")
            sync.edited(at: clock())
            scheduleSave()
            return
        }
        guard let expected = sync.beginSave(at: clock(), force: true) else { return }
        let result = await source?.saveBoard(roomID: roomID, expectedRevision: expected, document: data) ?? .failed
        sync.finish(result, at: clock())
        scheduleSave()
    }
}
```

- [ ] **Step 4: Run** — `swift test --filter BoardStoreTests` → 7 pass. Run the full suite.
- [ ] **Step 5: Commit** — `git commit -m "Native Canvas: board store with undo and saving"`.

---

### Task 1.10: Rendering, the view, and pan/zoom

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/BoardColor.swift`
- Create: `apps/mac/Sources/Orion/Canvas/BoardTextLayout.swift`, `BoardRenderer.swift`, `NativeCanvasView.swift`, `BoardEventView.swift`, `BoardInteraction.swift`, `Chrome/BoardChrome.swift`
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/BoardColorTests.swift`, `apps/mac/Tests/OrionTests/Canvas/BoardInteractionNavigationTests.swift`

**Interfaces:**
- Consumes: `BoardStore` (1.9), geometry, camera
- Produces:
  - `public struct BoardRGBA: Equatable, Sendable { r, g, b, a: Double }`, `public enum BoardColor { static func parse(_:) -> BoardRGBA?; static func adapted(_:dark:) -> BoardRGBA }`
  - `enum BoardTextLayout { static func font(size:family:) -> NSFont; static func swiftUIFont(size:family:) -> Font; static func size(of:fontSize:family:lineHeight:) -> CGSize }`
  - `struct BoardRenderer { camera, dark, screenImage: (String) -> NSImage?, libraryImage: (String) -> NSImage?, textColor: Color, gridColor: Color, selectionColor: Color; func draw(_ elements: [BoardElement], selection: Set<String>, marquee: CGRect?, editingTextID: String?, in context: inout GraphicsContext, size: CGSize) }`
  - `struct NativeCanvasView: View { init(store: BoardStore, screenImage: @escaping (String) -> NSImage?, libraryImage: @escaping (String) -> NSImage?) }`
  - `@MainActor final class BoardInteraction` with `init(store:)`, `enum Drag` (this task: `.none`, `.panning(last: CGPoint)`), `var drag`, `var spaceHeld`, `mouseDown(at:modifiers:clickCount:)`, `mouseDragged(to:modifiers:)`, `mouseUp(at:modifiers:)`, `scroll(dx:dy:precise:modifiers:at:)`, `magnify(by:at:)`, `keyDown(_ event: NSEvent) -> Bool`, `keyUp(_ event: NSEvent) -> Bool`, `cursor: NSCursor`
  - `struct BoardChrome: View { init(store: BoardStore) }`, which in this task shows only the status banner

- [ ] **Step 1: Write the failing tests**

```swift
// BoardColorTests.swift
import Testing
@testable import OrionAppCore

struct BoardColorTests {
    @Test func parsesHex() {
        #expect(BoardColor.parse("#ff0000") == BoardRGBA(r: 1, g: 0, b: 0, a: 1))
        #expect(BoardColor.parse("#0f0") == BoardRGBA(r: 0, g: 1, b: 0, a: 1))
        #expect(BoardColor.parse("#0000ff80")?.a == 128.0 / 255)
        #expect(BoardColor.parse("transparent") == nil)
        #expect(BoardColor.parse("red") == nil)
    }

    @Test func darkModeLiftsOnlyDarkInk() {
        let ink = BoardRGBA(r: 0.12, g: 0.12, b: 0.12, a: 1)
        #expect(BoardColor.adapted(ink, dark: true) == BoardRGBA(r: 0.976, g: 0.976, b: 0.976, a: 1))
        #expect(BoardColor.adapted(ink, dark: false) == ink)
        let red = BoardRGBA(r: 1, g: 0, b: 0, a: 1)
        #expect(BoardColor.adapted(red, dark: true) == red)
        let blue = BoardRGBA(r: 0, g: 0, b: 1, a: 1)
        #expect(BoardColor.adapted(blue, dark: true) == blue)
        let navy = BoardRGBA(r: 0.05, g: 0.05, b: 0.25, a: 1)
        #expect(BoardColor.adapted(navy, dark: true) == navy)
    }
}
```

```swift
// BoardInteractionNavigationTests.swift
import AppKit
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct BoardInteractionNavigationTests {
    /// Kept here: BoardStore holds its source weakly.
    private let source = FakeBoardSource()

    private func ready() async -> (BoardStore, BoardInteraction) {
        let store = BoardStore(roomID: "main", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        #expect(store.load == .ready)
        store.viewSize = CGSize(width: 800, height: 600)
        return (store, BoardInteraction(store: store))
    }

    @Test func twoFingerScrollPans() async {
        let (store, interaction) = await ready()
        interaction.scroll(dx: 30, dy: -20, precise: true, modifiers: [], at: .zero)
        #expect(store.camera.toView(.zero) == CGPoint(x: 30, y: -20))
    }

    @Test func commandScrollAndPinchZoomAroundThePointer() async {
        let (store, interaction) = await ready()
        let anchor = CGPoint(x: 400, y: 300)
        let before = store.camera.toScene(anchor)
        interaction.magnify(by: 0.5, at: anchor)
        #expect(store.camera.zoom == 1.5)
        let after = store.camera.toScene(anchor)
        #expect(abs(after.x - before.x) < 1e-9 && abs(after.y - before.y) < 1e-9)
        interaction.scroll(dx: 0, dy: 10, precise: true, modifiers: .command, at: anchor)
        #expect(store.camera.zoom > 1.5)
    }

    @Test func handToolDragPans() async {
        let (store, interaction) = await ready()
        store.tool = .hand
        interaction.mouseDown(at: CGPoint(x: 10, y: 10), modifiers: [], clickCount: 1)
        interaction.mouseDragged(to: CGPoint(x: 60, y: 30), modifiers: [])
        interaction.mouseUp(at: CGPoint(x: 60, y: 30), modifiers: [])
        #expect(store.camera.toView(.zero) == CGPoint(x: 50, y: 20))
    }
}
```

- [ ] **Step 2: Run to confirm failure.**

- [ ] **Step 3: Write `BoardColor.swift`**

```swift
public struct BoardRGBA: Equatable, Sendable {
    public var r: Double, g: Double, b: Double, a: Double
    public init(r: Double, g: Double, b: Double, a: Double) { self.r = r; self.g = g; self.b = b; self.a = a }
}

public enum BoardColor {
    /// "#rgb", "#rrggbb" or "#rrggbbaa". "transparent" and anything else give nil (draw nothing).
    public static func parse(_ text: String) -> BoardRGBA? {
        guard text.hasPrefix("#") else { return nil }
        var hex = String(text.dropFirst())
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard hex.count == 6 || hex.count == 8, let value = UInt64(hex, radix: 16) else { return nil }
        let hasAlpha = hex.count == 8
        let r = Double((value >> (hasAlpha ? 24 : 16)) & 0xff) / 255
        let g = Double((value >> (hasAlpha ? 16 : 8)) & 0xff) / 255
        let b = Double((value >> (hasAlpha ? 8 : 0)) & 0xff) / 255
        let a = hasAlpha ? Double(value & 0xff) / 255 : 1
        return BoardRGBA(r: r, g: g, b: b, a: a)
    }

    /// In dark mode, near-black ink (dark and nearly grey) is drawn off-white so it stays readable.
    /// Saturated colours are unchanged, even dark ones: pure red and pure blue have a luminance
    /// under 0.25, so a luminance-only rule would turn them white.
    public static func adapted(_ colour: BoardRGBA, dark: Bool) -> BoardRGBA {
        guard dark else { return colour }
        let brightest = max(colour.r, colour.g, colour.b)
        let spread = brightest - min(colour.r, colour.g, colour.b)
        return brightest < 0.3 && spread < 0.1 ? BoardRGBA(r: 0.976, g: 0.976, b: 0.976, a: colour.a) : colour
    }
}
```

- [ ] **Step 4: Write `BoardTextLayout.swift`**

```swift
import AppKit
import SwiftUI

/// Board text uses the system font (monospaced for Excalidraw's code fonts 3 and 8), so drawing
/// and measuring always agree.
enum BoardTextLayout {
    static func isMonospaced(_ family: Int) -> Bool { family == 3 || family == 8 }

    static func font(size: Double, family: Int) -> NSFont {
        isMonospaced(family) ? .monospacedSystemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size)
    }

    static func swiftUIFont(size: Double, family: Int) -> Font {
        .system(size: size, design: isMonospaced(family) ? .monospaced : .default)
    }

    static func size(of text: String, fontSize: Double, family: Int, lineHeight: Double) -> CGSize {
        let font = font(size: fontSize, family: family)
        let lines = text.components(separatedBy: "\n")
        let width = lines.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return CGSize(width: ceil(max(width, fontSize / 2)), height: ceil(Double(lines.count) * fontSize * lineHeight))
    }
}
```

- [ ] **Step 5: Write `BoardRenderer.swift`**

```swift
import AppKit
import OrionAppCore
import SwiftUI

/// Draws a board into a SwiftUI Canvas. Elements are drawn in scene space; selection chrome in view space.
struct BoardRenderer {
    let camera: BoardCamera
    let dark: Bool
    let screenImage: (String) -> NSImage?
    let libraryImage: (String) -> NSImage?
    let textColor: Color
    let gridColor: Color
    let selectionColor: Color

    func draw(_ elements: [BoardElement], selection: Set<String>, marquee: CGRect?, editingTextID: String?,
              in context: inout GraphicsContext, size: CGSize) {
        drawGrid(in: &context, size: size)
        let visible = camera.visibleSceneRect(viewSize: size).insetBy(dx: -64, dy: -64)
        var scene = context
        scene.scaleBy(x: camera.zoom, y: camera.zoom)
        scene.translateBy(x: camera.scrollX, y: camera.scrollY)
        for element in elements where !element.isDeleted && element.id != editingTextID
            && BoardGeometry.bounds(of: element).intersects(visible) {
            draw(element, in: scene)
        }
        drawSelection(elements.filter { selection.contains($0.id) }, in: &context)
        if let marquee {
            let rect = camera.toView(marquee.standardized)
            context.fill(Path(rect), with: .color(selectionColor.opacity(0.08)))
            context.stroke(Path(rect), with: .color(selectionColor), lineWidth: 1)
        }
    }

    // MARK: Elements

    private func draw(_ element: BoardElement, in parent: GraphicsContext) {
        var context = parent
        context.opacity = element.opacity / 100
        let box = BoardGeometry.box(of: element)
        if element.angle != 0 {
            context.translateBy(x: box.midX, y: box.midY)
            context.rotate(by: .radians(element.angle))
            context.translateBy(x: -box.midX, y: -box.midY)
        }
        let stroke = colour(element.strokeColor)
        let fill = colour(element.backgroundColor)
        let style = strokeStyle(for: element)
        switch element.kind {
        case .rectangle:
            let radius = element.roundness == nil ? 0 : min(32, min(box.width, box.height) * 0.25)
            let path = Path(roundedRect: box, cornerRadius: radius)
            if let fill { context.fill(path, with: .color(fill)) }
            if let stroke { context.stroke(path, with: .color(stroke), style: style) }
        case .ellipse:
            let path = Path(ellipseIn: box)
            if let fill { context.fill(path, with: .color(fill)) }
            if let stroke { context.stroke(path, with: .color(stroke), style: style) }
        case .diamond:
            var path = Path()
            path.addLines([CGPoint(x: box.midX, y: box.minY), CGPoint(x: box.maxX, y: box.midY),
                           CGPoint(x: box.midX, y: box.maxY), CGPoint(x: box.minX, y: box.midY)])
            path.closeSubpath()
            if let fill { context.fill(path, with: .color(fill)) }
            if let stroke { context.stroke(path, with: .color(stroke), style: style) }
        case .line, .arrow:
            drawLinear(element, stroke: stroke, fill: fill, style: style, in: context)
        case .freedraw:
            drawFreedraw(element, stroke: stroke, in: context)
        case .text:
            drawText(element, colour: stroke ?? textColor, in: context)
        case .image:
            drawImage(element.customData?["orionLibraryItemId"]?.stringValue.flatMap(libraryImage), in: box, context: context)
        case .embeddable:
            drawImage(BoardFactory.screenID(fromLink: element.link).flatMap(screenImage), in: box, context: context)
        case .frame:
            drawFrame(element, box: box, in: context)
        case .other:
            context.stroke(Path(box), with: .color(gridColor), style: StrokeStyle(lineWidth: 1 / camera.zoom, dash: [6 / camera.zoom]))
        }
    }

    private func drawLinear(_ element: BoardElement, stroke: Color?, fill: Color?, style: StrokeStyle, in context: GraphicsContext) {
        let points = element.points.map { CGPoint(x: element.x + $0.x, y: element.y + $0.y) }
        guard points.count >= 2 else { return }
        var path = Path()
        path.addLines(points)
        if BoardGeometry.isClosedLine(element), let fill {
            var shape = path
            shape.closeSubpath()
            context.fill(shape, with: .color(fill))
        }
        guard let stroke else { return }
        context.stroke(path, with: .color(stroke), style: style)
        let head = max(10, element.strokeWidth * 4)
        if element["endArrowhead"]?.stringValue != nil, let last = points.last {
            context.stroke(arrowhead(at: last, from: points[points.count - 2], length: head), with: .color(stroke), style: StrokeStyle(lineWidth: element.strokeWidth, lineCap: .round, lineJoin: .round))
        }
        if element["startArrowhead"]?.stringValue != nil, let first = points.first {
            context.stroke(arrowhead(at: first, from: points[1], length: head), with: .color(stroke), style: StrokeStyle(lineWidth: element.strokeWidth, lineCap: .round, lineJoin: .round))
        }
    }

    private func arrowhead(at tip: CGPoint, from previous: CGPoint, length: Double) -> Path {
        let angle = atan2(Double(tip.y - previous.y), Double(tip.x - previous.x))
        let spread = Double.pi / 7
        var path = Path()
        path.move(to: CGPoint(x: tip.x - length * cos(angle - spread), y: tip.y - length * sin(angle - spread)))
        path.addLine(to: tip)
        path.addLine(to: CGPoint(x: tip.x - length * cos(angle + spread), y: tip.y - length * sin(angle + spread)))
        return path
    }

    private func drawFreedraw(_ element: BoardElement, stroke: Color?, in context: GraphicsContext) {
        guard let stroke else { return }
        let points = element.points.map { CGPoint(x: element.x + $0.x, y: element.y + $0.y) }
        guard let first = points.first else { return }
        var path = Path()
        path.move(to: first)
        // Smooth through midpoints so a fast stroke doesn't look jagged.
        for index in 1..<max(points.count, 1) {
            let mid = CGPoint(x: (points[index - 1].x + points[index].x) / 2, y: (points[index - 1].y + points[index].y) / 2)
            path.addQuadCurve(to: mid, control: points[index - 1])
        }
        if let last = points.last { path.addLine(to: last) }
        context.stroke(path, with: .color(stroke), style: StrokeStyle(lineWidth: element.strokeWidth * 2, lineCap: .round, lineJoin: .round))
    }

    private func drawText(_ element: BoardElement, colour: Color, in context: GraphicsContext) {
        let lineHeight = element.fontSize * element.lineHeight
        let font = BoardTextLayout.swiftUIFont(size: element.fontSize, family: element.fontFamily)
        let lines = element.text.components(separatedBy: "\n")
        let total = Double(lines.count) * lineHeight
        let top: Double = switch element.verticalAlign {
        case "middle": element.y + (element.height - total) / 2
        case "bottom": element.y + element.height - total
        default: element.y
        }
        for (index, line) in lines.enumerated() {
            let y = top + Double(index) * lineHeight
            let (x, anchor): (Double, UnitPoint) = switch element.textAlign {
            case "center": (element.x + element.width / 2, .top)
            case "right": (element.x + element.width, .topTrailing)
            default: (element.x, .topLeading)
            }
            context.draw(Text(line).font(font).foregroundStyle(colour), at: CGPoint(x: x, y: y), anchor: anchor)
        }
    }

    private func drawImage(_ image: NSImage?, in box: CGRect, context: GraphicsContext) {
        guard let image else {
            context.fill(Path(box), with: .color(gridColor.opacity(0.35)))
            context.stroke(Path(box), with: .color(gridColor), lineWidth: 1 / camera.zoom)
            return
        }
        var clipped = context
        clipped.clip(to: Path(box))
        let size = image.size
        let scale = max(box.width / max(size.width, 1), box.height / max(size.height, 1))
        let drawn = CGRect(x: box.minX, y: box.minY, width: size.width * scale, height: size.height * scale)
        clipped.draw(Image(nsImage: image), in: drawn)
        context.stroke(Path(box), with: .color(gridColor), lineWidth: 1 / camera.zoom)
    }

    private func drawFrame(_ element: BoardElement, box: CGRect, in context: GraphicsContext) {
        let border = element.strokeColor == "#bbb" ? gridColor : (colour(element.strokeColor) ?? gridColor)
        context.stroke(Path(roundedRect: box, cornerRadius: 8 / camera.zoom), with: .color(border), lineWidth: 1.5 / camera.zoom)
        guard let name = element.name, !name.isEmpty else { return }
        let label = Text(name).font(.system(size: 12 / camera.zoom, weight: .semibold)).foregroundStyle(textColor.opacity(0.7))
        context.draw(label, at: CGPoint(x: box.minX, y: box.minY - 6 / camera.zoom), anchor: .bottomLeading)
    }

    // MARK: Chrome

    private func drawGrid(in context: inout GraphicsContext, size: CGSize) {
        let step = (camera.zoom >= 0.4 ? 24.0 : 120.0) * camera.zoom
        guard step >= 6 else { return }
        let origin = camera.toView(CGPoint.zero) // bare `.zero` is ambiguous between the CGPoint and CGRect overloads
        var y = origin.y.truncatingRemainder(dividingBy: step)
        while y < size.height {
            var x = origin.x.truncatingRemainder(dividingBy: step)
            while x < size.width {
                context.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(gridColor.opacity(0.5)))
                x += step
            }
            y += step
        }
    }

    private func drawSelection(_ selected: [BoardElement], in context: inout GraphicsContext) {
        guard !selected.isEmpty else { return }
        for element in selected {
            context.stroke(Path(camera.toView(BoardGeometry.bounds(of: element)).insetBy(dx: -4, dy: -4)),
                           with: .color(selectionColor), lineWidth: 1)
        }
        guard selected.count == 1, let only = selected.first, only.angle == 0 else { return }
        let box = camera.toView(BoardGeometry.box(of: only)).insetBy(dx: -4, dy: -4)
        for handle in BoardHandleDrawing.points(of: box) {
            let square = CGRect(x: handle.x - 4, y: handle.y - 4, width: 8, height: 8)
            context.fill(Path(square), with: .color(.white))
            context.stroke(Path(square), with: .color(selectionColor), lineWidth: 1)
        }
    }

    // MARK: Style

    private func colour(_ text: String) -> Color? {
        guard let rgba = BoardColor.parse(text) else { return nil }
        let adapted = BoardColor.adapted(rgba, dark: dark)
        return Color(.sRGB, red: adapted.r, green: adapted.g, blue: adapted.b, opacity: adapted.a)
    }

    private func strokeStyle(for element: BoardElement) -> StrokeStyle {
        let width = element.strokeWidth
        return switch element.strokeStyle {
        case "dashed": StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: [8, 8 + width])
        case "dotted": StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: [1.5, 6 + width])
        default: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        }
    }
}

/// The eight handle positions of a box (Task 1.11 adds hit-testing in OrionAppCore's BoardHandles).
enum BoardHandleDrawing {
    static func points(of box: CGRect) -> [CGPoint] {
        [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.midX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
         CGPoint(x: box.maxX, y: box.midY), CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.midX, y: box.maxY),
         CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.minX, y: box.midY)]
    }
}
```

- [ ] **Step 6: Write `BoardInteraction.swift`**

```swift
import AppKit
import OrionAppCore

/// Turns pointer, scroll and key input into board changes. This file handles navigation;
/// BoardInteraction+Select (1.11) and BoardInteraction+Create (1.12) handle the other tools.
@MainActor
final class BoardInteraction {
    enum Drag {
        case none
        case panning(last: CGPoint)
    }

    let store: BoardStore
    var drag: Drag = .none
    var spaceHeld = false

    init(store: BoardStore) { self.store = store }

    var cursor: NSCursor {
        if case .panning = drag { return .closedHand }
        if spaceHeld || store.tool == .hand { return .openHand }
        return store.tool == .select ? .arrow : .crosshair
    }

    func mouseDown(at point: CGPoint, modifiers: NSEvent.ModifierFlags, clickCount: Int) {
        if store.tool == .hand || spaceHeld {
            drag = .panning(last: point)
            return
        }
        toolDown(at: point, modifiers: modifiers, clickCount: clickCount)
    }

    func mouseDragged(to point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        if case .panning(let last) = drag {
            store.camera.pan(by: CGSize(width: point.x - last.x, height: point.y - last.y))
            drag = .panning(last: point)
            return
        }
        toolDragged(to: point, modifiers: modifiers)
    }

    func mouseUp(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        if case .panning = drag {
            drag = .none
            return
        }
        toolUp(at: point, modifiers: modifiers)
    }

    /// Two-finger scroll pans. ⌘ or ⌃ with the wheel zooms around the pointer. A plain mouse
    /// wheel pans vertically (⇧ for horizontal).
    func scroll(dx: CGFloat, dy: CGFloat, precise: Bool, modifiers: NSEvent.ModifierFlags, at point: CGPoint) {
        if modifiers.contains(.command) || modifiers.contains(.control) {
            let factor = exp(Double(dy) * (precise ? 0.01 : 0.1))
            store.camera.setZoom(store.camera.zoom * factor, keeping: point)
            return
        }
        let scale: CGFloat = precise ? 1 : 10
        if !precise && modifiers.contains(.shift) {
            store.camera.pan(by: CGSize(width: dy * scale, height: 0))
        } else {
            store.camera.pan(by: CGSize(width: dx * scale, height: dy * scale))
        }
    }

    func magnify(by amount: CGFloat, at point: CGPoint) {
        store.camera.setZoom(store.camera.zoom * (1 + Double(amount)), keeping: point)
    }

    func keyDown(_ event: NSEvent) -> Bool {
        if event.keyCode == 49, store.editingTextID == nil {
            spaceHeld = true
            return true
        }
        return toolKeyDown(event)
    }

    func keyUp(_ event: NSEvent) -> Bool {
        guard event.keyCode == 49 else { return false }
        spaceHeld = false
        return true
    }

    // Other tools. Tasks 1.11 and 1.12 replace these bodies.
    func toolDown(at point: CGPoint, modifiers: NSEvent.ModifierFlags, clickCount: Int) {}
    func toolDragged(to point: CGPoint, modifiers: NSEvent.ModifierFlags) {}
    func toolUp(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {}
    func toolKeyDown(_ event: NSEvent) -> Bool { false }
}
```

- [ ] **Step 7: Write `BoardEventView.swift`**

```swift
import AppKit
import SwiftUI

/// Catches pointer, scroll, pinch and key input over the board and hands it to BoardInteraction.
struct BoardEventCatcher: NSViewRepresentable {
    let interaction: BoardInteraction

    func makeNSView(context: Context) -> BoardEventView {
        let view = BoardEventView()
        view.interaction = interaction
        return view
    }

    func updateNSView(_ view: BoardEventView, context: Context) {
        view.interaction = interaction
        view.window?.invalidateCursorRects(for: view)
    }
}

final class BoardEventView: NSView {
    var interaction: BoardInteraction?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        interaction?.mouseDown(at: point(event), modifiers: event.modifierFlags, clickCount: event.clickCount)
        refreshCursor()
    }

    override func mouseDragged(with event: NSEvent) {
        interaction?.mouseDragged(to: point(event), modifiers: event.modifierFlags)
    }

    override func mouseUp(with event: NSEvent) {
        interaction?.mouseUp(at: point(event), modifiers: event.modifierFlags)
        refreshCursor()
    }

    override func scrollWheel(with event: NSEvent) {
        interaction?.scroll(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas,
                            modifiers: event.modifierFlags, at: point(event))
    }

    override func magnify(with event: NSEvent) {
        interaction?.magnify(by: event.magnification, at: point(event))
    }

    override func keyDown(with event: NSEvent) {
        if interaction?.keyDown(event) != true { super.keyDown(with: event) }
        refreshCursor()
    }

    override func keyUp(with event: NSEvent) {
        if interaction?.keyUp(event) != true { super.keyUp(with: event) }
        refreshCursor()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: interaction?.cursor ?? .arrow)
    }

    private func refreshCursor() { window?.invalidateCursorRects(for: self) }
    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
}
```

- [ ] **Step 8: Write `Chrome/BoardChrome.swift` (status banner only)**

```swift
import OrionDesignSystem
import SwiftUI

/// Everything drawn over the board. This task adds the status banner; Task 1.13 adds the dock,
/// zoom control and shape panel.
struct BoardChrome: View {
    let store: BoardStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: OrionSpacing.xs) {
            if let banner {
                HStack(spacing: OrionSpacing.sm) {
                    Text(banner.text)
                    if let action = banner.action {
                        Button(action.title, action: action.run).buttonStyle(.borderless)
                    }
                }
                .font(OrionFont.ui(size: 13))
                .padding(.horizontal, OrionSpacing.md)
                .padding(.vertical, OrionSpacing.xs)
                .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .rect(cornerRadius: OrionRadius.small))
            }
            if let notice = store.notice {
                Text(notice)
                    .font(OrionFont.ui(size: 13))
                    .padding(.horizontal, OrionSpacing.md)
                    .padding(.vertical, OrionSpacing.xs)
                    .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .capsule)
            }
            Spacer()
        }
        .padding(.top, OrionSpacing.md)
        .frame(maxWidth: .infinity)
    }

    private struct Banner {
        struct Action { let title: String; let run: () -> Void }
        let text: String
        let action: Action?
    }

    private var banner: Banner? {
        if store.load == .failed {
            return Banner(text: "Couldn't open this Canvas.", action: .init(title: "Try again") { Task { await store.reload() } })
        }
        switch store.sync.phase {
        case .conflict:
            return Banner(text: "This Canvas changed somewhere else.", action: .init(title: "Reload") { Task { await store.reload() } })
        case .failed:
            return Banner(text: "Not saved yet.", action: .init(title: "Retry save") { store.retrySave() })
        default:
            return nil
        }
    }
}
```

`OrionRadius.small` must exist; check `packages/orion-design-system/Sources/OrionDesignSystem/Tokens/OrionRadius.swift` and use the smallest radius token it defines if the name differs.

- [ ] **Step 9: Write `NativeCanvasView.swift`**

```swift
import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The native Canvas board.
struct NativeCanvasView: View {
    let store: BoardStore
    let screenImage: (String) -> NSImage?
    let libraryImage: (String) -> NSImage?
    @State private var interaction: BoardInteraction
    @Environment(\.colorScheme) private var scheme

    init(store: BoardStore, screenImage: @escaping (String) -> NSImage?, libraryImage: @escaping (String) -> NSImage?) {
        self.store = store
        self.screenImage = screenImage
        self.libraryImage = libraryImage
        _interaction = State(initialValue: BoardInteraction(store: store))
    }

    var body: some View {
        ZStack {
            Canvas(rendersAsynchronously: false) { context, size in
                renderer.draw(store.elements, selection: store.selection, marquee: store.marquee,
                              editingTextID: store.editingTextID, in: &context, size: size)
            }
            .accessibilityLabel("Canvas")
            BoardEventCatcher(interaction: interaction)
            BoardChrome(store: store)
        }
        .background(OrionColorRole.canvas.resolve(in: scheme))
        .clipped()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            store.viewSize = size
            fitIfNeeded()
        }
        .onChange(of: store.needsInitialFit) { fitIfNeeded() }
        .task(id: store.roomID) { await store.open() }
        .onDisappear { Task { await store.flushSave() } }
    }

    private var renderer: BoardRenderer {
        BoardRenderer(
            camera: store.camera, dark: scheme == .dark, screenImage: screenImage, libraryImage: libraryImage,
            textColor: OrionColorRole.textPrimary.resolve(in: scheme),
            gridColor: OrionColorRole.border.resolve(in: scheme),
            selectionColor: OrionColorRole.selection.resolve(in: scheme)
        )
    }

    private func fitIfNeeded() {
        guard store.needsInitialFit, store.viewSize.width > 0 else { return }
        store.fitAll()
        store.didFit()
    }
}
```

- [ ] **Step 10: Run** — `cd apps/mac && swift build && swift test --filter "BoardColorTests|BoardInteractionNavigationTests"` → 5 pass. Full suite green.
- [ ] **Step 11: Commit** — `git commit -m "Native Canvas: renderer, board view and pan/zoom"`.

---

### Task 1.11: Selecting, moving, resizing, marquee and keyboard

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/BoardHandles.swift`
- Create: `apps/mac/Sources/Orion/Canvas/BoardInteraction+Select.swift`, `BoardInteraction+Keys.swift`
- Modify: `apps/mac/Sources/Orion/Canvas/BoardInteraction.swift` (add `Drag` cases; route `toolDown`/`toolDragged`/`toolUp`/`toolKeyDown` to the new functions)
- Modify: `apps/mac/Sources/Orion/Canvas/BoardRenderer.swift` (replace `BoardHandleDrawing.points` with `BoardHandles.position`, then delete `BoardHandleDrawing`)
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/BoardHandlesTests.swift`, `apps/mac/Tests/OrionTests/Canvas/BoardInteractionSelectTests.swift`

**Interfaces:**
- Produces:
  - `public enum BoardHandle: String, CaseIterable, Sendable { topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left }`
  - `public enum BoardHandles { static func position(_:of:) -> CGPoint; static func hit(_:rect:radius:) -> BoardHandle?; static func resized(_:handle:to:keepAspect:) -> CGRect }`
  - `BoardInteraction.Drag` gains `.moving(last: CGPoint)`, `.resizing(id: String, handle: BoardHandle, original: CGRect)`, `.marquee(start: CGPoint, additive: Set<String>)`
  - `BoardInteraction.selectDown/selectDragged/selectUp`, `BoardInteraction.handleKey(_:) -> Bool`
  - Store-level helpers used by chrome: `BoardInteraction.deleteSelection()`, `duplicateSelection()`, `selectAll()`

Behaviour (copy into the PR description):
- Click an element: select it (and the rest of its group). ⇧-click toggles. Click empty board: clear, then drag a marquee (⇧ keeps the existing selection).
- Drag a selected element: move the whole selection. On release, frames adopt elements whose centre lands inside them.
- Drag a handle (single unrotated selection only): resize. ⇧ keeps aspect on corners.
- Keys (only while not editing text): ⌫/⌦ delete · ⌘A all · ⌘D duplicate · ⌘Z undo · ⇧⌘Z redo · Esc clear selection and go back to Select · arrows nudge 1 (⇧ 10) · ⌘= / ⌘- zoom ladder · ⌘0 100% · ⇧1 fit all · ]/[ with ⌘ bring to front / send to back · tool letters (V H F P R O Y D L A T 9 E) with no modifiers.

- [ ] **Step 1: Write the failing tests**

```swift
// BoardHandlesTests.swift
import CoreGraphics
import Testing
@testable import OrionAppCore

struct BoardHandlesTests {
    private let box = CGRect(x: 0, y: 0, width: 100, height: 50)

    @Test func positionsAndHits() {
        #expect(BoardHandles.position(.bottomRight, of: box) == CGPoint(x: 100, y: 50))
        #expect(BoardHandles.position(.top, of: box) == CGPoint(x: 50, y: 0))
        #expect(BoardHandles.hit(CGPoint(x: 99, y: 52), rect: box, radius: 6) == .bottomRight)
        #expect(BoardHandles.hit(CGPoint(x: 50, y: 25), rect: box, radius: 6) == nil)
    }

    @Test func resizingMovesOnlyTheGrabbedEdges() {
        #expect(BoardHandles.resized(box, handle: .right, to: CGPoint(x: 150, y: 999), keepAspect: false) == CGRect(x: 0, y: 0, width: 150, height: 50))
        #expect(BoardHandles.resized(box, handle: .topLeft, to: CGPoint(x: 20, y: 10), keepAspect: false) == CGRect(x: 20, y: 10, width: 80, height: 40))
        #expect(BoardHandles.resized(box, handle: .left, to: CGPoint(x: 140, y: 0), keepAspect: false) == CGRect(x: 100, y: 0, width: 40, height: 50))
    }

    @Test func shiftKeepsTheShape() {
        let result = BoardHandles.resized(box, handle: .bottomRight, to: CGPoint(x: 200, y: 60), keepAspect: true)
        #expect(result == CGRect(x: 0, y: 0, width: 200, height: 100))
    }

    @Test func neverCollapses() {
        let result = BoardHandles.resized(box, handle: .right, to: CGPoint(x: 0, y: 0), keepAspect: false)
        #expect(result.width >= 1)
    }
}
```

```swift
// BoardInteractionSelectTests.swift
import AppKit
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct BoardInteractionSelectTests {
    private func ready() async throws -> (BoardStore, BoardInteraction) {
        let source = FakeBoardSource()
        source.readResult = .ok(revision: 1, document: try BoardDocument.decode(Data(BoardTestBoard.json.utf8)))
        let store = BoardStore(roomID: "main", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        store.viewSize = CGSize(width: 800, height: 600)
        return (store, BoardInteraction(store: store))
    }

    @Test func clickSelectsAndDragMoves() async throws {
        let (store, interaction) = try await ready()
        interaction.mouseDown(at: CGPoint(x: 50, y: 50), modifiers: [], clickCount: 1)
        #expect(store.selection == ["a"])
        interaction.mouseDragged(to: CGPoint(x: 70, y: 60), modifiers: [])
        interaction.mouseUp(at: CGPoint(x: 70, y: 60), modifiers: [])
        #expect(store.document.element(id: "a")?.x == 30)
        store.undo()
        #expect(store.document.element(id: "a")?.x == 10)
    }

    @Test func emptyDragDrawsAMarquee() async throws {
        let (store, interaction) = try await ready()
        interaction.mouseDown(at: CGPoint(x: 0, y: 0), modifiers: [], clickCount: 1)
        interaction.mouseDragged(to: CGPoint(x: 400, y: 400), modifiers: [])
        #expect(store.marquee != nil)
        interaction.mouseUp(at: CGPoint(x: 400, y: 400), modifiers: [])
        #expect(store.selection == ["a", "b"])
        #expect(store.marquee == nil)
    }

    @Test func handleDragResizes() async throws {
        let (store, interaction) = try await ready()
        store.select(["a"])
        // "a" is x 10…110, y 10…110; its bottom-right handle sits 4pt outside the box.
        // The bottom-right edge follows the pointer: x 10…210, y 10…160.
        interaction.mouseDown(at: CGPoint(x: 114, y: 114), modifiers: [], clickCount: 1)
        interaction.mouseDragged(to: CGPoint(x: 210, y: 160), modifiers: [])
        interaction.mouseUp(at: CGPoint(x: 210, y: 160), modifiers: [])
        let a = try #require(store.document.element(id: "a"))
        #expect(a.width == 200 && a.height == 150)
    }

    @Test func shiftClickToggles() async throws {
        let (store, interaction) = try await ready()
        interaction.mouseDown(at: CGPoint(x: 50, y: 50), modifiers: [], clickCount: 1)
        interaction.mouseUp(at: CGPoint(x: 50, y: 50), modifiers: [])
        interaction.mouseDown(at: CGPoint(x: 250, y: 250), modifiers: .shift, clickCount: 1)
        interaction.mouseUp(at: CGPoint(x: 250, y: 250), modifiers: .shift)
        #expect(store.selection == ["a", "b"])
    }

    @Test func deleteAndDuplicate() async throws {
        let (store, interaction) = try await ready()
        store.select(["a"])
        interaction.duplicateSelection()
        #expect(store.elements.count == 3)
        interaction.deleteSelection()
        #expect(store.elements.count == 2)
        interaction.selectAll()
        #expect(store.selection.count == 2)
    }
}

enum BoardTestBoard {
    static let json = #"""
    {"version":1,"elements":[
    {"id":"a","type":"rectangle","x":10,"y":10,"width":100,"height":100,"backgroundColor":"#ff0000","strokeWidth":2},
    {"id":"b","type":"rectangle","x":200,"y":200,"width":100,"height":100,"backgroundColor":"#00ff00","strokeWidth":2}
    ],"screens":[]}
    """#
}
```

- [ ] **Step 2: Run to confirm failure.**

- [ ] **Step 3: Write `BoardHandles.swift`**

```swift
import CoreGraphics

public enum BoardHandle: String, CaseIterable, Sendable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
}

public enum BoardHandles {
    public static func position(_ handle: BoardHandle, of rect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: CGPoint(x: rect.minX, y: rect.minY)
        case .top: CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: CGPoint(x: rect.maxX, y: rect.minY)
        case .right: CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
        case .bottom: CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
        case .left: CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    public static func hit(_ point: CGPoint, rect: CGRect, radius: Double) -> BoardHandle? {
        BoardHandle.allCases.first { handle in
            let p = position(handle, of: rect)
            return abs(Double(p.x - point.x)) <= radius && abs(Double(p.y - point.y)) <= radius
        }
    }

    /// `original` with the grabbed edges moved to `point`. ⇧ (keepAspect) keeps the shape on corner handles.
    public static func resized(_ original: CGRect, handle: BoardHandle, to point: CGPoint, keepAspect: Bool) -> CGRect {
        var minX = Double(original.minX), maxX = Double(original.maxX)
        var minY = Double(original.minY), maxY = Double(original.maxY)
        let px = Double(point.x), py = Double(point.y)
        switch handle {
        case .topLeft: minX = px; minY = py
        case .top: minY = py
        case .topRight: maxX = px; minY = py
        case .right: maxX = px
        case .bottomRight: maxX = px; maxY = py
        case .bottom: maxY = py
        case .bottomLeft: minX = px; maxY = py
        case .left: minX = px
        }
        var rect = CGRect(x: min(minX, maxX), y: min(minY, maxY), width: max(abs(maxX - minX), 1), height: max(abs(maxY - minY), 1))
        let corner: Set<BoardHandle> = [.topLeft, .topRight, .bottomLeft, .bottomRight]
        if keepAspect, corner.contains(handle), original.width > 0, original.height > 0 {
            let scale = max(Double(rect.width / original.width), Double(rect.height / original.height))
            let width = Double(original.width) * scale, height = Double(original.height) * scale
            let anchor = position(opposite(handle), of: original)
            let x = handle == .topLeft || handle == .bottomLeft ? Double(anchor.x) - width : Double(anchor.x)
            let y = handle == .topLeft || handle == .topRight ? Double(anchor.y) - height : Double(anchor.y)
            rect = CGRect(x: x, y: y, width: width, height: height)
        }
        return rect
    }

    private static func opposite(_ handle: BoardHandle) -> BoardHandle {
        switch handle {
        case .topLeft: .bottomRight
        case .top: .bottom
        case .topRight: .bottomLeft
        case .right: .left
        case .bottomRight: .topLeft
        case .bottom: .top
        case .bottomLeft: .topRight
        case .left: .right
        }
    }
}
```

- [ ] **Step 4: Update `BoardInteraction.swift`**

Replace the `Drag` enum and the four tool stubs with:

```swift
    enum Drag {
        case none
        case panning(last: CGPoint)
        case moving(last: CGPoint)
        case resizing(id: String, handle: BoardHandle, original: CGRect)
        case marquee(start: CGPoint, additive: Set<String>)
    }
```

```swift
    func toolDown(at point: CGPoint, modifiers: NSEvent.ModifierFlags, clickCount: Int) {
        if store.tool == .select { selectDown(at: point, modifiers: modifiers, clickCount: clickCount) }
    }
    func toolDragged(to point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        if store.tool == .select { selectDragged(to: point, modifiers: modifiers) }
    }
    func toolUp(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        if store.tool == .select { selectUp(at: point, modifiers: modifiers) }
    }
    func toolKeyDown(_ event: NSEvent) -> Bool { handleKey(event) }
```

In `BoardRenderer.drawSelection`, replace `BoardHandleDrawing.points(of: box)` with `BoardHandle.allCases.map { BoardHandles.position($0, of: box) }` and delete the `BoardHandleDrawing` enum.

- [ ] **Step 5: Write `BoardInteraction+Select.swift`**

```swift
import AppKit
import OrionAppCore

extension BoardInteraction {
    /// Hit tolerance: 6 points on screen, whatever the zoom.
    var tolerance: Double { 6 / store.camera.zoom }

    func selectDown(at point: CGPoint, modifiers: NSEvent.ModifierFlags, clickCount: Int) {
        if let (id, handle, box) = handleUnder(point) {
            store.beginChange()
            drag = .resizing(id: id, handle: handle, original: box)
            return
        }
        let scene = store.camera.toScene(point)
        if let hit = BoardGeometry.topmostHit(scene, in: store.elements, tolerance: tolerance),
           let element = store.document.element(id: hit), !element.isLocked {
            let group = groupOf(hit)
            if modifiers.contains(.shift) {
                store.select(store.selection.isSuperset(of: group) ? store.selection.subtracting(group) : store.selection.union(group))
            } else if !store.selection.contains(hit) {
                store.select(group)
            }
            if store.selection.contains(hit) {
                store.beginChange()
                drag = .moving(last: scene)
            }
            return
        }
        let keep = modifiers.contains(.shift) ? store.selection : []
        if !modifiers.contains(.shift) { store.select([]) }
        drag = .marquee(start: scene, additive: keep)
    }

    func selectDragged(to point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let scene = store.camera.toScene(point)
        switch drag {
        case .moving(let last):
            let delta = CGSize(width: scene.x - last.x, height: scene.y - last.y)
            let selection = store.selection
            let ids = store.ids
            store.applyLive { BoardEditing.move(selection, by: delta, in: &$0, ids: ids) }
            drag = .moving(last: scene)
        case .resizing(let id, let handle, let original):
            let rect = BoardHandles.resized(original, handle: handle, to: scene, keepAspect: modifiers.contains(.shift))
            let ids = store.ids
            store.applyLive { BoardEditing.resize(id, to: rect, in: &$0, ids: ids) }
        case .marquee(let start, let additive):
            let rect = CGRect(x: min(start.x, scene.x), y: min(start.y, scene.y), width: abs(scene.x - start.x), height: abs(scene.y - start.y))
            store.marquee = rect
            store.select(additive.union(BoardGeometry.ids(inside: rect, of: store.elements)))
        default:
            break
        }
    }

    func selectUp(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        switch drag {
        case .moving:
            let selection = store.selection
            let ids = store.ids
            store.applyLive { BoardEditing.assignFrames(BoardEditing.expanded(selection, in: $0), in: &$0, ids: ids) }
            store.endChange()
        case .resizing:
            store.endChange()
        case .marquee:
            store.marquee = nil
        default:
            break
        }
        drag = .none
    }

    func deleteSelection() {
        let selection = store.selection
        guard !selection.isEmpty else { return }
        let ids = store.ids
        store.edit { BoardEditing.delete(selection, in: &$0, ids: ids) }
        store.select([])
    }

    func duplicateSelection() {
        let selection = store.selection
        guard !selection.isEmpty else { return }
        let ids = store.ids
        var copies: Set<String> = []
        store.edit { copies = BoardEditing.duplicate(selection, in: &$0, ids: ids) }
        store.select(copies)
    }

    func selectAll() {
        store.select(Set(store.elements.filter { !$0.isDeleted && $0.containerID == nil }.map(\.id)))
    }

    /// The element and the rest of its outermost group.
    private func groupOf(_ id: String) -> Set<String> {
        guard let element = store.document.element(id: id), let outer = element.groupIDs.last else { return [id] }
        return Set(store.elements.filter { $0.groupIDs.contains(outer) }.map(\.id))
    }

    /// A resize handle under the pointer: one unrotated selected element only.
    private func handleUnder(_ point: CGPoint) -> (String, BoardHandle, CGRect)? {
        guard store.selection.count == 1, let id = store.selection.first,
              let element = store.document.element(id: id), element.angle == 0, !element.isLocked else { return nil }
        let box = BoardGeometry.box(of: element)
        let viewBox = store.camera.toView(box).insetBy(dx: -4, dy: -4)
        guard let handle = BoardHandles.hit(point, rect: viewBox, radius: 6) else { return nil }
        return (id, handle, box)
    }
}
```

- [ ] **Step 6: Write `BoardInteraction+Keys.swift`**

```swift
import AppKit
import OrionAppCore

extension BoardInteraction {
    func handleKey(_ event: NSEvent) -> Bool {
        guard store.editingTextID == nil else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let command = flags.contains(.command)
        let shift = flags.contains(.shift)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

        switch event.keyCode {
        case 51, 117: deleteSelection(); return true                       // ⌫ ⌦
        case 53: store.select([]); store.tool = .select; return true       // esc
        case 123: nudge(dx: shift ? -10 : -1, dy: 0); return true
        case 124: nudge(dx: shift ? 10 : 1, dy: 0); return true
        case 125: nudge(dx: 0, dy: shift ? 10 : 1); return true
        case 126: nudge(dx: 0, dy: shift ? -10 : -1); return true
        case 18 where shift && !command: store.fitAll(); return true       // ⇧1
        default: break
        }

        if command {
            switch key {
            case "z": shift ? store.redo() : store.undo()
            case "a": selectAll()
            case "d": duplicateSelection()
            case "=", "+": store.zoom(to: BoardCamera.nextZoom(after: store.camera.zoom, zoomingIn: true))
            case "-": store.zoom(to: BoardCamera.nextZoom(after: store.camera.zoom, zoomingIn: false))
            case "0": store.zoom(to: 1)
            case "]": reorder(front: true)
            case "[": reorder(front: false)
            default: return false
            }
            return true
        }
        if flags.isDisjoint(with: [.control, .option, .command]), let tool = BoardTool.forShortcut(key) {
            store.tool = tool
            return true
        }
        return false
    }

    private func nudge(dx: Double, dy: Double) {
        let selection = store.selection
        guard !selection.isEmpty else { return }
        let ids = store.ids
        store.edit { BoardEditing.move(selection, by: CGSize(width: dx, height: dy), in: &$0, ids: ids) }
    }

    private func reorder(front: Bool) {
        let selection = store.selection
        guard !selection.isEmpty else { return }
        store.edit { front ? BoardEditing.bringToFront(selection, in: &$0) : BoardEditing.sendToBack(selection, in: &$0) }
    }
}
```

- [ ] **Step 7: Run** — `swift test --filter "BoardHandlesTests|BoardInteractionSelectTests"` → 9 pass. Full suite green.
- [ ] **Step 8: Commit** — `git commit -m "Native Canvas: select, move, resize, marquee and shortcuts"`.

---

### Task 1.12: Creating shapes, pen, eraser and text

**Files:**
- Create: `apps/mac/Sources/Orion/Canvas/BoardInteraction+Create.swift`, `BoardTextEditor.swift`
- Modify: `apps/mac/Sources/Orion/Canvas/BoardInteraction.swift` (add `Drag` cases; route non-select tools)
- Modify: `apps/mac/Sources/Orion/Canvas/BoardInteraction+Select.swift` (double-click on text → edit it)
- Modify: `apps/mac/Sources/Orion/Canvas/NativeCanvasView.swift` (add `BoardTextEditor` to the ZStack, above `BoardEventCatcher`, below `BoardChrome`)
- Test: `apps/mac/Tests/OrionTests/Canvas/BoardInteractionCreateTests.swift`

**Interfaces:**
- Consumes: `BoardFactory` (1.5), `BoardTextLayout` (1.10)
- Produces:
  - `Drag` gains `.creating(id: String, start: CGPoint, tool: BoardTool)`, `.drawing(id: String, points: [CGPoint])`, `.erasing(erased: Set<String>)`
  - `BoardInteraction.createDown/createDragged/createUp`, `BoardInteraction.beginText(at: CGPoint)`, `BoardInteraction.commitText(_ text: String)`
  - `struct BoardTextEditor: View { init(store: BoardStore, interaction: BoardInteraction) }`

Behaviour:
- Rectangle/Ellipse/Diamond/Triangle/Frame: press-drag draws from corner to corner (⇧ = square). A click without a drag (under 6 pt) makes a 120×120 shape (Frame: 480×640) centred on the click. Then the tool goes back to Select and the new element is selected.
- Line/Arrow: press-drag from start to end. A click makes nothing.
- Pen: press-drag draws. The tool stays Pen.
- Eraser: everything the pointer passes over while pressed is deleted (one undo step).
- Text: click places an empty text box and opens the editor. Double-click on a text element (Select tool) edits it. The editor commits on Return without ⇧, on clicking away, or on Esc. Empty text is removed. A committed text's size is measured with `BoardTextLayout.size`.
- Image tool: nothing here (Task 1.14).
- New elements get a frame if they land in one (`assignFrames`).

- [ ] **Step 1: Write the failing tests**

```swift
import AppKit
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct BoardInteractionCreateTests {
    /// Kept here: BoardStore holds its source weakly.
    private let source = FakeBoardSource()

    private func ready() async -> (BoardStore, BoardInteraction) {
        let store = BoardStore(roomID: "main", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        #expect(store.load == .ready)
        store.viewSize = CGSize(width: 800, height: 600)
        return (store, BoardInteraction(store: store))
    }

    private func drag(_ interaction: BoardInteraction, from a: CGPoint, to b: CGPoint, modifiers: NSEvent.ModifierFlags = []) {
        interaction.mouseDown(at: a, modifiers: modifiers, clickCount: 1)
        interaction.mouseDragged(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), modifiers: modifiers)
        interaction.mouseDragged(to: b, modifiers: modifiers)
        interaction.mouseUp(at: b, modifiers: modifiers)
    }

    @Test func dragDrawsARectangleThenSelects() async throws {
        let (store, interaction) = await ready()
        store.tool = .rectangle
        drag(interaction, from: CGPoint(x: 10, y: 20), to: CGPoint(x: 110, y: 70))
        let element = try #require(store.elements.first)
        #expect(element.kind == .rectangle && element.x == 10 && element.width == 100 && element.height == 50)
        #expect(store.tool == .select)
        #expect(store.selection == [element.id])
        store.undo()
        #expect(store.elements.isEmpty)
    }

    @Test func shiftMakesASquareAndClickMakesDefault() async throws {
        let (store, interaction) = await ready()
        store.tool = .ellipse
        drag(interaction, from: .zero, to: CGPoint(x: 100, y: 40), modifiers: .shift)
        #expect(store.elements.last?.width == 100 && store.elements.last?.height == 100)
        store.tool = .triangle
        interaction.mouseDown(at: CGPoint(x: 300, y: 300), modifiers: [], clickCount: 1)
        interaction.mouseUp(at: CGPoint(x: 300, y: 300), modifiers: [])
        let triangle = try #require(store.elements.last)
        #expect(triangle.kind == .line && triangle.width == 120 && BoardGeometry.isClosedLine(triangle))
    }

    @Test func arrowAndPen() async throws {
        let (store, interaction) = await ready()
        store.tool = .arrow
        drag(interaction, from: CGPoint(x: 0, y: 0), to: CGPoint(x: 50, y: 80))
        #expect(store.elements.last?.points.last == BoardPoint(x: 50, y: 80))
        store.tool = .pen
        drag(interaction, from: CGPoint(x: 0, y: 0), to: CGPoint(x: 20, y: 20))
        #expect(store.elements.last?.kind == .freedraw)
        #expect((store.elements.last?.points.count ?? 0) >= 3)
        #expect(store.tool == .pen)
    }

    @Test func eraserRemovesWhatItTouchesInOneStep() async throws {
        let (store, interaction) = await ready()
        store.tool = .rectangle
        drag(interaction, from: CGPoint(x: 0, y: 0), to: CGPoint(x: 50, y: 50))
        store.tool = .rectangle
        drag(interaction, from: CGPoint(x: 100, y: 0), to: CGPoint(x: 150, y: 50))
        store.tool = .eraser
        drag(interaction, from: CGPoint(x: 0, y: 25), to: CGPoint(x: 150, y: 25))
        #expect(store.elements.isEmpty)
        store.undo()
        #expect(store.elements.count == 2)
    }

    @Test func textIsPlacedEditedAndMeasured() async throws {
        let (store, interaction) = await ready()
        store.tool = .text
        interaction.mouseDown(at: CGPoint(x: 40, y: 40), modifiers: [], clickCount: 1)
        interaction.mouseUp(at: CGPoint(x: 40, y: 40), modifiers: [])
        let id = try #require(store.editingTextID)
        interaction.commitText("Hello\nworld")
        let text = try #require(store.document.element(id: id))
        #expect(text.text == "Hello\nworld")
        #expect(text.height == 50)
        #expect(store.editingTextID == nil)
        store.tool = .text
        interaction.mouseDown(at: CGPoint(x: 400, y: 400), modifiers: [], clickCount: 1)
        interaction.mouseUp(at: CGPoint(x: 400, y: 400), modifiers: [])
        interaction.commitText("   ")
        #expect(store.elements.count == 1)
    }
}
```

- [ ] **Step 2: Run to confirm failure.**

- [ ] **Step 3: Extend `BoardInteraction.swift`**

Add to `Drag`:

```swift
        case creating(id: String, start: CGPoint, tool: BoardTool)
        case drawing(id: String, points: [CGPoint])
        case erasing(erased: Set<String>)
```

Replace the three pointer routing functions:

```swift
    func toolDown(at point: CGPoint, modifiers: NSEvent.ModifierFlags, clickCount: Int) {
        switch store.tool {
        case .select: selectDown(at: point, modifiers: modifiers, clickCount: clickCount)
        case .hand, .image: break
        default: createDown(at: point, modifiers: modifiers)
        }
    }
    func toolDragged(to point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        switch store.tool {
        case .select: selectDragged(to: point, modifiers: modifiers)
        case .hand, .image: break
        default: createDragged(to: point, modifiers: modifiers)
        }
    }
    func toolUp(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        switch store.tool {
        case .select: selectUp(at: point, modifiers: modifiers)
        case .hand, .image: break
        default: createUp(at: point, modifiers: modifiers)
        }
    }
```

In `BoardInteraction+Select.swift`, at the top of the branch where a hit was found in `selectDown`, add:

```swift
            if clickCount == 2, element.kind == .text {
                store.select([hit])
                store.editingTextID = hit
                return
            }
```

- [ ] **Step 4: Write `BoardInteraction+Create.swift`**

```swift
import AppKit
import OrionAppCore

extension BoardInteraction {
    /// Under this many screen points a press counts as a click.
    static let clickSlop = 6.0

    func createDown(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let scene = store.camera.toScene(point)
        let ids = store.ids
        let style = store.style
        switch store.tool {
        case .text:
            beginText(at: scene)
        case .eraser:
            store.beginChange()
            drag = .erasing(erased: [])
            eraseAt(scene)
        case .pen:
            let element = BoardFactory.freedraw(points: [scene], style: style, ids: ids)
            store.beginChange()
            store.applyLive { $0.append(element) }
            drag = .drawing(id: element.id, points: [scene])
        default:
            guard let element = newElement(tool: store.tool, rect: CGRect(origin: scene, size: .zero), from: scene, to: scene) else { return }
            store.beginChange()
            store.applyLive { $0.append(element) }
            drag = .creating(id: element.id, start: scene, tool: store.tool)
        }
    }

    func createDragged(to point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let scene = store.camera.toScene(point)
        switch drag {
        case .creating(let id, let start, let tool):
            var end = scene
            if modifiers.contains(.shift), tool != .line, tool != .arrow {
                let side = max(abs(scene.x - start.x), abs(scene.y - start.y))
                end = CGPoint(x: start.x + (scene.x >= start.x ? side : -side), y: start.y + (scene.y >= start.y ? side : -side))
            }
            replace(id, tool: tool, from: start, to: end)
        case .drawing(let id, var points):
            points.append(scene)
            let ids = store.ids
            let style = store.style
            store.applyLive { elements in
                guard let index = elements.firstIndex(where: { $0.id == id }) else { return }
                elements[index] = BoardFactory.freedraw(points: points, style: style, ids: ids).copy(id: id)
            }
            drag = .drawing(id: id, points: points)
        case .erasing:
            eraseAt(scene)
        default:
            break
        }
    }

    func createUp(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let scene = store.camera.toScene(point)
        switch drag {
        case .creating(let id, let start, let tool):
            let travelled = hypot(scene.x - start.x, scene.y - start.y) * store.camera.zoom
            if travelled < Self.clickSlop {
                if tool == .line || tool == .arrow {
                    store.cancelChange()
                    drag = .none
                    return
                }
                let size = tool == .frame ? CGSize(width: 480, height: 640) : CGSize(width: BoardFactory.defaultSize, height: BoardFactory.defaultSize)
                let origin = CGPoint(x: start.x - size.width / 2, y: start.y - size.height / 2)
                replace(id, tool: tool, from: origin, to: CGPoint(x: origin.x + size.width, y: origin.y + size.height))
            }
            let ids = store.ids
            store.applyLive { BoardEditing.assignFrames([id], in: &$0, ids: ids) }
            store.endChange()
            store.select([id])
            store.tool = .select
        case .drawing(let id, _):
            let ids = store.ids
            store.applyLive { BoardEditing.assignFrames([id], in: &$0, ids: ids) }
            store.endChange()
        case .erasing:
            store.endChange()
        default:
            break
        }
        drag = .none
    }

    // MARK: Text

    func beginText(at scene: CGPoint) {
        let element = BoardFactory.text("", at: scene, size: CGSize(width: 1, height: store.style.fontSize * 1.25),
                                        style: store.style, ids: store.ids)
        store.beginChange()
        store.applyLive { $0.append(element) }
        store.select([element.id])
        store.editingTextID = element.id
        store.tool = .select
    }

    /// Ends text editing. Empty text is removed.
    func commitText(_ text: String) {
        guard let id = store.editingTextID else { return }
        store.editingTextID = nil
        store.beginChange()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let ids = store.ids
        store.applyLive { elements in
            guard let index = elements.firstIndex(where: { $0.id == id }) else { return }
            if trimmed.isEmpty {
                elements.remove(at: index)
                return
            }
            var element = elements[index]
            element.text = text
            let size = BoardTextLayout.size(of: text, fontSize: element.fontSize, family: element.fontFamily, lineHeight: element.lineHeight)
            element.width = size.width
            element.height = size.height
            element.touch(nowMilliseconds: ids.nowMilliseconds(), nonce: ids.makeNonce())
            elements[index] = element
            BoardEditing.assignFrames([id], in: &elements, ids: ids)
        }
        store.endChange()
        if trimmed.isEmpty { store.select([]) }
    }

    // MARK: Helpers

    private func newElement(tool: BoardTool, rect: CGRect, from: CGPoint, to: CGPoint) -> BoardElement? {
        let ids = store.ids, style = store.style
        return switch tool {
        case .rectangle: BoardFactory.shape(.rectangle, rect: rect, style: style, ids: ids)
        case .ellipse: BoardFactory.shape(.ellipse, rect: rect, style: style, ids: ids)
        case .diamond: BoardFactory.shape(.diamond, rect: rect, style: style, ids: ids)
        case .triangle: BoardFactory.triangle(rect: rect, style: style, ids: ids)
        case .frame: BoardFactory.frame(rect: rect, name: "Frame", ids: ids)
        case .line: BoardFactory.linear(.line, from: from, to: to, style: style, ids: ids)
        case .arrow: BoardFactory.linear(.arrow, from: from, to: to, style: style, ids: ids)
        default: nil
        }
    }

    private func replace(_ id: String, tool: BoardTool, from start: CGPoint, to end: CGPoint) {
        let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
        guard let fresh = newElement(tool: tool, rect: rect, from: start, to: end)?.copy(id: id) else { return }
        store.applyLive { elements in
            guard let index = elements.firstIndex(where: { $0.id == id }) else { return }
            elements[index] = fresh
        }
    }

    private func eraseAt(_ scene: CGPoint) {
        guard case .erasing(var erased) = drag,
              let hit = BoardGeometry.topmostHit(scene, in: store.elements, tolerance: tolerance) else { return }
        erased.insert(hit)
        let ids = store.ids
        store.applyLive { BoardEditing.delete([hit], in: &$0, ids: ids) }
        drag = .erasing(erased: erased)
    }
}
```

- [ ] **Step 5: Write `BoardTextEditor.swift`**

```swift
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The text box shown while a text element is being typed. Commits on Return, Esc, or losing focus.
struct BoardTextEditor: View {
    let store: BoardStore
    let interaction: BoardInteraction
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let id = store.editingTextID, let element = store.document.element(id: id) {
                let origin = store.camera.toView(CGPoint(x: element.x, y: element.y))
                TextField("", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(BoardTextLayout.swiftUIFont(size: element.fontSize * store.camera.zoom, family: element.fontFamily))
                    .fixedSize()
                    .frame(minWidth: 40 * store.camera.zoom, alignment: .topLeading)
                    .focused($focused)
                    .onAppear { draft = element.text; focused = true }
                    .onSubmit { interaction.commitText(draft) }
                    .onExitCommand { interaction.commitText(draft) }
                    .onChange(of: focused) { _, isFocused in if !isFocused { interaction.commitText(draft) } }
                    .offset(x: origin.x, y: origin.y)
                    .id(id)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Only the text field takes clicks; the rest of the board stays reachable underneath.
        .allowsHitTesting(store.editingTextID != nil)
    }
}
```

The field's top-left sits at the element's top-left. The test only covers `commitText`, so check placement by eye in step 7.

In `NativeCanvasView.body` ZStack, after `BoardEventCatcher(interaction: interaction)` add `BoardTextEditor(store: store, interaction: interaction)`.

- [ ] **Step 6: Run** — `swift test --filter BoardInteractionCreateTests` → 5 pass. Full suite green.
- [ ] **Step 7: Look at it** — run `./scripts/preview.sh` (or `swift run Orion` from `apps/mac`) with the setting on (Task 1.15), or temporarily host `NativeCanvasView` in a SwiftUI `#Preview` with a `FakeBoardSource`. Draw each shape, type text, check the text box sits where the text renders, and attach a screenshot to the report.
- [ ] **Step 8: Commit** — `git commit -m "Native Canvas: drawing tools, eraser and text editing"`.

---

### Task 1.13: Dock, zoom control and shape panel

**Files:**
- Modify: `packages/orion-design-system/scripts/generate-phosphor-icons.mjs` (add icons to `ICONS`)
- Modify: `packages/orion-design-system/Sources/OrionDesignSystem/Icons/PhosphorPaths.swift` (regenerated)
- Modify: `packages/orion-design-system/Sources/OrionDesignSystem/Icons/OrionIcon.swift` (new cases)
- Create: `apps/mac/Sources/Orion/Canvas/Chrome/CanvasDock.swift`, `ZoomControl.swift`, `ShapePanel.swift`, `BoardPalette.swift`
- Modify: `apps/mac/Sources/Orion/Canvas/Chrome/BoardChrome.swift` (place the dock, zoom control and panel)
- Modify: `apps/mac/Sources/Orion/Canvas/NativeCanvasView.swift` (pass `interaction` to `BoardChrome`)
- Test: `apps/mac/Tests/OrionTests/Canvas/ShapePanelModelTests.swift`

**Interfaces:**
- Produces:
  - `OrionIcon` cases: `cursor, hand, frameCorners, square, circle, triangle, diamond, lineSegment, arrowUpRight, textT, image, eraser, shapes, minus, magnifyingGlassPlus, magnifyingGlassMinus, copy, arrowLineUp, arrowLineDown` (Phosphor names: `cursor, hand, frame-corners, square, circle, triangle, diamond, line-segment, arrow-up-right, text-t, image, eraser, shapes, minus, magnifying-glass-plus, magnifying-glass-minus, copy, arrow-line-up, arrow-line-down`). `pencil`, `trash` and `plus` already exist.
  - `enum BoardPalette { static let swatches: [String] }`, the eight brand-safe swatches: `["#1e1e1e", "#737373", "#ef4444", "#f97316", "#eab308", "#22c55e", "#3b82f6", "#a855f7"]` (Tailwind 500s from the web palette, plus ink)
  - `struct ShapePanelModel { init(selected: [BoardElement]); controls: BoardControls (union); stroke: String?; fill: String??; strokeWidth: Double?; strokeStyle: String?; rounded: Bool?; opacity: Double?; fontSize: Double? }`. A value is nil when the selection disagrees.
  - `BoardChrome.init(store: BoardStore, interaction: BoardInteraction)` (signature change)

Layout and copy (match the web dock):
- **Dock**: left edge, vertically centred, `OrionSpacing.md` from the edge. Group 1: Select, Hand. Divider. Group 2: Frame, Pen, Shapes (one button that opens a popover with Rectangle, Ellipse, Triangle, Diamond, Line, Arrow, and shows the last-used shape's icon), Text, Image, Eraser. Each button is 32×32, icon `PixelIconView(icon, scale: 1)` at 16 px, tooltip `"<Label> (<Shortcut>)"`, e.g. "Rectangle (R)". The active tool's button has `OrionColorRole.selection` at 0.18 opacity as its background. Background: `WorkspaceChrome.surface(in:)`, border `OrionColorRole.border`, radius `OrionRadius` medium token. No shadow.
- **Zoom control**: bottom-right, `OrionSpacing.md` inset. `[–] [100%] [+]`. The percentage is a menu: "Zoom to 50%", "Zoom to 100%", "Zoom to 200%", "Zoom to fit" (calls `store.fitAll()`).
- **Shape panel**: right edge, top, width 240, shown when the selection has at least one element whose `BoardControls.panel` is true. Sections with these exact titles, each shown only when its control applies: **Text** (Size stepper 8–200), **Fill** (None + swatches + `ColorPicker`), **Stroke** (swatches + `ColorPicker`, Thickness stepper 1–8, Style segmented Solid/Dashed/Dotted), **Corners** (segmented Square/Rounded), **Appearance** (Opacity slider 0–100 %). Footer row: icon buttons Duplicate (⌘D), Bring to front, Send to back, Delete (⌫). Every change calls `store.edit { BoardEditing.apply(change, to: selection, …) }` and also updates `store.style` so the next new shape uses it.
- Hex from `ColorPicker`: convert the `Color` to sRGB components via `NSColor(color).usingColorSpace(.sRGB)` and format `#rrggbb` lowercase.

- [ ] **Step 1: Regenerate icons**

```bash
cd packages/orion-design-system
# add the 19 entries to ICONS in scripts/generate-phosphor-icons.mjs (Swift case → Phosphor file name, list above)
mkdir -p /tmp/phosphor && cd /tmp/phosphor && npm pack @phosphor-icons/core && tar xzf phosphor-icons-core-*.tgz
cd - && node scripts/generate-phosphor-icons.mjs /tmp/phosphor/package/assets
```

Add the 19 cases to `OrionIcon` (the `case` lines near the top), then run `swift build` in `packages/orion-design-system`.

- [ ] **Step 2: Write the failing test**

```swift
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
```

- [ ] **Step 3: Implement `ShapePanel.swift`** (model + view)

```swift
import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// What the shape panel shows for the current selection. A nil value means "mixed".
struct ShapePanelModel {
    let controls: BoardControls
    let stroke: String?
    /// `.some(nil)` = no fill, `nil` = mixed.
    let fill: String??
    let strokeWidth: Double?
    let strokeStyle: String?
    let rounded: Bool?
    let opacity: Double?
    let fontSize: Double?

    init(selected: [BoardElement]) {
        let applicable = selected.filter { BoardControls.applicable(to: $0).panel }
        var union = BoardControls(panel: false, fill: false, stroke: false, thickness: false, style: false, corners: false, opacity: false, fontSize: false)
        for element in applicable {
            let c = BoardControls.applicable(to: element)
            union.panel = union.panel || c.panel; union.fill = union.fill || c.fill; union.stroke = union.stroke || c.stroke
            union.thickness = union.thickness || c.thickness; union.style = union.style || c.style
            union.corners = union.corners || c.corners; union.opacity = union.opacity || c.opacity; union.fontSize = union.fontSize || c.fontSize
        }
        controls = union
        func agreed<T: Equatable>(_ values: [T]) -> T? { values.first.flatMap { first in values.allSatisfy { $0 == first } ? first : nil } }
        stroke = agreed(applicable.map(\.strokeColor))
        let fills: [String?] = applicable.filter { BoardControls.applicable(to: $0).fill }.map { $0.backgroundColor == "transparent" ? nil : $0.backgroundColor }
        fill = fills.isEmpty ? nil : (fills.allSatisfy { $0 == fills[0] } ? .some(fills[0]) : nil)
        strokeWidth = agreed(applicable.map(\.strokeWidth))
        strokeStyle = agreed(applicable.map(\.strokeStyle))
        rounded = agreed(applicable.filter { $0.kind == .rectangle }.map { $0.roundness != nil })
        opacity = agreed(applicable.map(\.opacity))
        fontSize = agreed(applicable.filter { $0.kind == .text }.map(\.fontSize))
    }
}
```

Then write `struct ShapePanel: View { let store: BoardStore; let interaction: BoardInteraction }` following the layout above. Each control calls:

```swift
    private func apply(_ change: BoardStyleChange) {
        let selection = store.selection
        let ids = store.ids
        store.edit { BoardEditing.apply(change, to: selection, in: &$0, ids: ids) }
        switch change {
        case .fill(let colour): store.style.backgroundColor = colour ?? "transparent"
        case .stroke(let colour): store.style.strokeColor = colour
        case .strokeWidth(let width): store.style.strokeWidth = min(8, max(1, width))
        case .strokeStyle(let style): store.style.strokeStyle = style
        case .rounded(let rounded): store.style.rounded = rounded
        case .opacity(let opacity): store.style.opacity = min(100, max(0, opacity))
        case .fontSize(let size): store.style.fontSize = min(200, max(8, size))
        }
    }
```

Sliders and steppers must call `apply` on **release/commit**, not on every tick (use `Slider(value:in:onEditingChanged:)` and apply when editing ends), so one drag is one undo step.

- [ ] **Step 4: Write `CanvasDock.swift`, `ZoomControl.swift`, `BoardPalette.swift`** per the layout section. `CanvasDock` takes `store` and an `onImage: () -> Void` closure (Task 1.14 passes the real picker; until then `BoardChrome` passes `{ store.tool = .image }`).

- [ ] **Step 5: Place them in `BoardChrome`**

```swift
struct BoardChrome: View {
    let store: BoardStore
    let interaction: BoardInteraction
    var onImage: () -> Void = {}
    // … existing banner code stays …
    var body: some View {
        ZStack {
            statusStack                     // the existing VStack, renamed
            HStack { CanvasDock(store: store, onImage: onImage); Spacer() }.padding(.leading, OrionSpacing.md)
            VStack { Spacer(); HStack { Spacer(); ZoomControl(store: store) } }.padding(OrionSpacing.md)
            VStack { HStack { Spacer(); if ShapePanelModel(selected: store.selectedElements).controls.panel { ShapePanel(store: store, interaction: interaction) } }; Spacer() }
                .padding(OrionSpacing.md)
        }
    }
}
```

Update `NativeCanvasView` to `BoardChrome(store: store, interaction: interaction)`.

- [ ] **Step 6: Run** — `swift test --filter ShapePanelModelTests` (3 pass), full suite, then look at it (light and dark) and attach screenshots of: dock with the Shapes popover open, the panel for a rectangle, the panel for text, the zoom menu.
- [ ] **Step 7: Commit** — `git commit -m "Native Canvas: dock, zoom control and shape panel"`.

---

### Task 1.14: Pictures on the board

**Files:**
- Create: `apps/mac/Sources/Orion/Canvas/BoardImages.swift`
- Modify: `apps/mac/Sources/Orion/Canvas/NativeCanvasView.swift` (drop + paste + image tool → picker)
- Test: `apps/mac/Tests/OrionTests/Canvas/BoardImagesTests.swift`

**Interfaces:**
- Consumes: `ShelfCore` upload (`OrionClient.upload(_:token:) -> ShelfUploadResponse` with `itemId`), the same token and client the Inspiration screen uses (find how `InspirationModel` uploads; reuse its uploader rather than writing a new one), `LibraryItem.imageUrl`
- Produces:
  - `@MainActor @Observable final class BoardImages` with `init(upload: @escaping (Data, String) async -> UUID?, fetch: @escaping (UUID) async -> NSImage?)`, `func image(for libraryItemID: String) -> NSImage?` (cached, fetches on first ask), and `func place(_ data: Data, mimeType: String, at scene: CGPoint, in store: BoardStore) async -> Bool`
  - Behaviour of `place`: show the picture straight away from local data (cache it under a temporary key), upload it, then add an image element at its pixel size scaled to at most 480 wide, centred on `scene`. If the upload fails, remove nothing (nothing was added yet) and `store.say("Couldn't add that picture. Try again.")`.

Accepted inputs: `.png`, `.jpeg`, `.gif`, `.webp`, `.heic` file URLs or raw image data from drop or paste (⌘V while the board has focus), up to 20 MB. The Image tool opens an `NSOpenPanel` for images and places the picture at the centre of the view.

- [ ] **Step 1: Write the failing tests**

```swift
import AppKit
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct BoardImagesTests {
    /// Kept here: BoardStore holds its source weakly.
    private let source = FakeBoardSource()

    private func pngData() throws -> Data {
        let image = NSImage(size: NSSize(width: 960, height: 480))
        image.lockFocus(); NSColor.red.setFill(); NSRect(x: 0, y: 0, width: 960, height: 480).fill(); image.unlockFocus()
        let rep = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    @Test func placesAnUploadedPictureScaledDown() async throws {
        let store = BoardStore(roomID: "main", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        #expect(store.load == .ready)
        let item = UUID()
        let images = BoardImages(upload: { _, _ in item }, fetch: { _ in nil })
        let placed = await images.place(try pngData(), mimeType: "image/png", at: CGPoint(x: 0, y: 0), in: store)
        #expect(placed)
        let element = try #require(store.elements.first)
        #expect(element.kind == .image)
        #expect(element.width == 480 && element.height == 240)
        #expect(element.x == -240 && element.y == -120)
        #expect(element.customData?["orionLibraryItemId"] == .string(item.uuidString.lowercased()))
        #expect(images.image(for: item.uuidString.lowercased()) != nil)
    }

    @Test func failedUploadAddsNothing() async throws {
        let store = BoardStore(roomID: "main", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        #expect(store.load == .ready)
        let images = BoardImages(upload: { _, _ in nil }, fetch: { _ in nil })
        #expect(await images.place(try pngData(), mimeType: "image/png", at: .zero, in: store) == false)
        #expect(store.elements.isEmpty)
        #expect(store.notice == "Couldn't add that picture. Try again.")
    }

    @Test func refusesHugeOrNonImageData() async throws {
        let store = BoardStore(roomID: "main", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        #expect(store.load == .ready)
        let images = BoardImages(upload: { _, _ in UUID() }, fetch: { _ in nil })
        #expect(await images.place(Data("not an image".utf8), mimeType: "image/png", at: .zero, in: store) == false)
        #expect(store.elements.isEmpty)
    }
}
```

- [ ] **Step 2: Implement `BoardImages.swift`** with the interface above. Inside `place`: guard `data.count <= 20_000_000`, `let image = NSImage(data:)`, `image.size.width > 0`. Upload, then `store.edit { $0.append(BoardFactory.image(libraryItemID: id, rect: rect, ids: store.ids)) }`, then cache under the lowercased id. `image(for:)` returns the cache or starts one `fetch` per id (track in-flight ids so it fetches once), storing the result in an observable dictionary so the board redraws when it arrives.
- [ ] **Step 3: Wire into `NativeCanvasView`**: add `let images: BoardImages` to its init (Task 1.15 creates it). Use `libraryImage: images.image(for:)`. Add `.onDrop(of: [.image, .fileURL], …)` that converts the drop location with `store.camera.toScene`, `.onPasteCommand(of: [.image, .png, .tiff, .fileURL])` placing at the view centre, and pass `onImage:` to `BoardChrome` running an `NSOpenPanel` (`allowedContentTypes: [.image]`, one file).
- [ ] **Step 4: Run** — 3 tests pass, full suite green.
- [ ] **Step 5: Commit** — `git commit -m "Native Canvas: drop, paste and pick pictures onto the board"`.

---

### Task 1.15: Switch it on, wire it in, and accept

**Files:**
- Create: `apps/mac/Sources/Orion/Canvas/NativeCanvas.swift`
- Modify: `apps/mac/Sources/Orion/Shelf/Settings/SettingsView.swift` (add `NativeCanvasToggle` next to `WalyReadAloudToggle`)
- Modify: `apps/mac/Sources/Orion/Window/OrionRootView.swift` (Settings group shows both toggles)
- Modify: `apps/mac/Sources/Orion/Frame/FrameModel.swift` (don't route the page to the web Canvas tab when native is on; keep one `BoardStore` per room)
- Modify: `apps/mac/Sources/Orion/Workspace/WorkspaceScreen.swift:563` and `apps/mac/Sources/Orion/Project/ProjectScreen.swift:103` (use `NativeCanvasHost` when on)
- Modify: `docs/runbooks/orion-mac.md` (add "Native Canvas, Part 1" checklist)
- Test: `apps/mac/Tests/OrionTests/Canvas/NativeCanvasWiringTests.swift`

**Interfaces:**
- Produces:
  - `enum NativeCanvas { static let defaultsKey = "orion.nativeCanvas"; static var isOn: Bool }`
  - `struct NativeCanvasToggle: View`, label exactly **"Use the new Canvas"**, footnote exactly **"The new Canvas is drawn by the Mac app. Turn it off to go back to the old one."**
  - `FrameModel.boardStore(for roomID: String) -> BoardStore` (cached per room id, source = `self`)
  - `FrameModel.canvasTab(visible: Bool) -> String` returns `"user-flows"` only when visible **and** native is off, otherwise `"conversation"`. Use it at the three places that currently write `"user-flows"` (lines ~276, ~368, ~397).
  - `FrameModel.boardImages: BoardImages` (one for the app, built from the existing Inspiration upload path)
  - `struct NativeCanvasHost: View { init(frame: FrameModel) }` resolves `frame.visibleStream?.roomID`, shows `NativeCanvasView(...).id(roomID)`, and maps `screenImage` ids: a board id `ds-<uuid>` → strip the `ds-` prefix and find the `StreamScreen` in `frame.visibleStream?.screens` whose `id` matches it case-insensitively (stream ids are the bare design-screen uuid; the web makes board ids with `boardScreenId()` in `board-screen-id.ts`) → `ScreenCardStore.shared.image(for:)`; other ids → `nil` for now (Part 2 renders board-only screens).
  - **The `.id(roomID)` is required.** `NativeCanvasView` keeps its `BoardInteraction` in `@State`, created once from the first store. Without a new identity per room, switching rooms would draw the new room's board while clicks and keys still edit the old one.
  - Star focus: `FrameModel` already exposes `canvasStarID`/`workspaceScreenFocus`. In `NativeCanvasHost`, `.onChange(of: frame.canvasStarID)` finds the element with id `"star-section-" + id.lowercased()`, creating a 960×640 frame named after the Star (via `store.edit`) at the right of the content if it's missing, then fits the camera to it with `BoardCamera.fitting(…, maxZoom: 1)`. `workspaceScreenFocus` finds the embeddable whose link is `orion-screen://ds-<screenId lowercased>` and fits to it.

Why the tab change matters: if the web Canvas is mounted in the hidden page while the native board is open, both would save the same board and keep producing conflicts. With native on, the page stays on the conversation tab.

- [ ] **Step 1: Write the failing tests**

```swift
import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct NativeCanvasWiringTests {
    @Test func tabStaysOnConversationWhenNativeIsOn() {
        let defaults = UserDefaults.standard
        let old = defaults.object(forKey: NativeCanvas.defaultsKey)
        defer { defaults.set(old, forKey: NativeCanvas.defaultsKey) }
        let frame = FrameModel()
        defaults.set(false, forKey: NativeCanvas.defaultsKey)
        #expect(frame.canvasTab(visible: true) == "user-flows")
        defaults.set(true, forKey: NativeCanvas.defaultsKey)
        #expect(frame.canvasTab(visible: true) == "conversation")
        #expect(frame.canvasTab(visible: false) == "conversation")
    }

    @Test func oneStorePerRoom() {
        let frame = FrameModel()
        #expect(frame.boardStore(for: "a") === frame.boardStore(for: "a"))
        #expect(frame.boardStore(for: "a") !== frame.boardStore(for: "b"))
    }
}
```

- [ ] **Step 2: Implement** per the interface list. `NativeCanvas.isOn` reads `UserDefaults.standard.bool(forKey: defaultsKey)` (for non-view code such as `canvasTab`). `NativeCanvasToggle` uses `@AppStorage(NativeCanvas.defaultsKey)`. Views must also read the switch through `@AppStorage(NativeCanvas.defaultsKey) private var nativeCanvas = false`, not `NativeCanvas.isOn`: a plain `UserDefaults` read isn't observed, so flipping the switch wouldn't swap the Canvas until something else redrew. When the switch changes while a Canvas is open, call the same `FrameModel` method that sets the page's tab, so the web Canvas is unmounted (native on) or mounted again (native off). In `WorkspaceScreen` and `ProjectScreen`, replace `CanvasBoard(...)` with:

```swift
if nativeCanvas {
    NativeCanvasHost(frame: frame)
} else {
    CanvasBoard(frame: frame, webView: webView /* existing arguments unchanged */)
}
```

Keep every modifier that was attached to `CanvasBoard` in `WorkspaceScreen` (the `onGeometryChange` that sets `canvasFrame.rect` and the `onAppear` capture) attached to the `if/else` as a whole, by wrapping it in a `Group`. Waly's circle capture still works on geometry.

- [ ] **Step 3: Run** — 2 tests pass, full suite green. `swift build -c release` must also succeed (a past release-only compiler crash is in the git log: run it).
- [ ] **Step 4: Performance check** — add a temporary debug-only button (or use a scratch test board) that appends 2000 mixed shapes, pan and zoom with the trackpad, and record the frame rate with Instruments' "SwiftUI" or "Animation Hitches" template. Target 60 fps; it must not drop below 30. Paste the numbers in the report. Remove the temporary button before committing.
- [ ] **Step 5: Add the runbook checklist** to `docs/runbooks/orion-mac.md`:

```markdown
## Native Canvas, Part 1 (board)

Turn on Settings → "Use the new Canvas". Open a project with an existing web board.

1. Every shape from the web board shows in the same place (rectangles, ellipses, diamonds, triangles, lines, arrows, pen, text, frames, Star areas, screens).
2. Trackpad: two-finger pan, pinch zoom, ⌘-scroll zoom. Zoom reaches 1% and 3000%.
3. Each dock tool draws; shortcuts V H F P R O Y D L A T 9 E switch tools.
4. Select, ⇧-select, marquee, move, resize (⇧ keeps shape), delete, ⌘D, ⌘Z, ⇧⌘Z, arrows nudge.
5. Shape panel changes fill, stroke, thickness, style, corners, opacity and text size; each is one undo step.
6. Drop a PNG from Finder, paste a copied image, and use the Image tool. All three land and survive a relaunch.
7. Wait 2 s, quit Orion, open the same project on the website: every change is there and the web can edit it.
8. Edit on the website, then edit on the Mac without reloading: the Mac shows "This Canvas changed somewhere else." Reload fixes it.
9. Turn the switch off: the old Canvas is back with the same content.
```

- [ ] **Step 6: Walk the checklist with the owner.** Record pass/fail per line in the PR description. Fix failures before opening the Part 1 PR.
- [ ] **Step 7: Commit** — `git commit -m "Native Canvas: Settings switch, project wiring and acceptance checklist"`.

---

## Self-review notes (orchestrator)

- Spec coverage: board format and compatibility (1.1, 1.2, 1.15 step 7), tools and shortcuts (1.5, 1.11, 1.12, 1.13), pan/zoom (1.3, 1.10), undo (1.7, 1.9), saving and conflicts (1.7, 1.8, 1.9, 1.10 banner), images (1.14), switch and wiring (1.15), Star/screen focus (1.15), errors table (1.9 full board, 1.10 banners, 1.14 picture failure), performance (1.15 step 4).
- Not in Part 1 by design: live screens, Tweak/Code panels, build previews (Part 2). Board-only `screens[]` render as placeholders until Part 2 Task 2.2.
- Known simplifications (accepted in the spec): rotated elements can't be resized (only moved); frames don't clip their children; arrows are drawn straight even when Excalidraw stored them as curved.
- **Gaps while the switch is on, before later parts land.** With native on, the hidden page stays on the conversation tab, so `window.__orionBoard` never mounts. Two things that go through the web board stop working until their part ships: Waly's "draw on Canvas" (`FrameModel.applyWalyDrawing` keeps answering `pending` and times out after 150 s; fixed by Part 4 Task 4.1) and Build previews inside Star areas (`CanvasBoard` asks `__orionBoard.previewFrame`; fixed by Part 2 Task 2.6). The switch starts off, so only someone who opts in sees this. Add both lines to the Part 1 runbook checklist as known gaps, so they aren't reported as bugs.
