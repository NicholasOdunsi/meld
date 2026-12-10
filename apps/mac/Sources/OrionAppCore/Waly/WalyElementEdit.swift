import Foundation

/// One structured change to a circled element, as the action classifier returns it.
public struct WalyElementEdit: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case remove, insert, move, text, color, backgroundColor, fontSize, addClasses, removeClasses
    }

    public enum Snippet: String, Equatable, Sendable {
        case text, box, image, button
    }

    public enum Position: String, Equatable, Sendable {
        case before, after
        case insideStart = "inside-start"
        case insideEnd = "inside-end"
    }

    public let kind: Kind
    public let value: String?
    public let snippet: Snippet?
    public let position: Position?

    public init(kind: Kind, value: String? = nil, snippet: Snippet? = nil, position: Position? = nil) {
        self.kind = kind
        self.value = value
        self.snippet = snippet
        self.position = position
    }

    /// Reads the classifier's `edit` object. Nil when a required field for `kind` is missing.
    public static func parse(_ fields: [String: Any]) -> WalyElementEdit? {
        guard let raw = text(fields["kind"]), let kind = Kind(rawValue: raw) else { return nil }
        let value = text(fields["value"])
        if let value, value.utf16.count > 200 { return nil }
        let snippet = text(fields["snippet"]).flatMap(Snippet.init(rawValue:))
        let position = text(fields["position"]).flatMap(Position.init(rawValue:))
        switch kind {
        case .move:
            guard position != nil else { return nil }
        case .insert:
            guard snippet != nil else { return nil }
        case .text, .color, .backgroundColor, .fontSize, .addClasses, .removeClasses:
            guard value != nil else { return nil }
        case .remove:
            break
        }
        return WalyElementEdit(kind: kind, value: value, snippet: snippet, position: position)
    }

    private static func text(_ value: Any?) -> String? {
        guard let value, !(value is NSNull) else { return nil }
        return value as? String
    }
}
