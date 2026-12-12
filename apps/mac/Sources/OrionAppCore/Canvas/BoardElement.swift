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

    /// Sets the corner radius in Excalidraw's own `roundness.value`. 0 makes the corners square.
    public mutating func setCornerRadius(_ radius: Double) {
        raw["roundness"] = BoardCorners.roundness(forRadius: radius) ?? .null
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
