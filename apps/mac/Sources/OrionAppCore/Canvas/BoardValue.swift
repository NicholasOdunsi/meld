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
