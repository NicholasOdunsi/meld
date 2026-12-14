import Foundation

/// A message from a live screen frame. Anything that isn't `source: "orion-frame"`, or that breaks the
/// same limits as `live-messages.ts`, is dropped. Snapshot, zoom and pinch stay on the wire for the
/// web board; this enum is the set the Mac board acts on.
public enum LiveFrameMessage: Equatable, Sendable {
    case ready
    /// `computed` is what the page drew for the element (its font, colours, box), when the frame sent it.
    case picked(src: String, label: String, epoch: Int, computed: LiveComputed? = nil)
    case deselected
    case stuck
    case escape
    case error(String)
    case goto(String)
    case flowMoved(String)
    case history(undo: Bool)

    public init?(body: Any) {
        guard let fields = Self.dictionary(body),
              let source = fields["source"] as? String, source == "orion-frame",
              let type = fields["type"] as? String else { return nil }
        switch type {
        case "ready":
            guard Self.only(fields, ["source", "type"]) else { return nil }
            self = .ready
        case "picked":
            guard Self.only(fields, ["source", "type", "epoch", "src", "label", "computed"]),
                  let epoch = Self.epoch(fields["epoch"]),
                  let src = Self.text(fields["src"], min: 1, max: 155),
                  let label = Self.text(fields["label"], max: 100),
                  Self.computedOK(fields["computed"]) else { return nil }
            self = .picked(src: src, label: label, epoch: epoch, computed: Self.computed(fields["computed"]))
        case "deselected":
            guard Self.only(fields, ["source", "type"]) else { return nil }
            self = .deselected
        case "stuck":
            guard Self.only(fields, ["source", "type"]) else { return nil }
            self = .stuck
        case "escape":
            guard Self.only(fields, ["source", "type"]) else { return nil }
            self = .escape
        case "error":
            guard Self.only(fields, ["source", "type", "message"]),
                  let message = Self.text(fields["message"], max: 500) else { return nil }
            self = .error(message)
        case "flow-moved":
            guard Self.only(fields, ["source", "type", "boardScreenId"]),
                  let id = fields["boardScreenId"] as? String, BoardDocument.isValidScreenID(id) else { return nil }
            self = .flowMoved(id)
        case "goto":
            guard Self.only(fields, ["source", "type", "screenKey"]),
                  let key = fields["screenKey"] as? String, BoardDocument.isValidScreenID(key) else { return nil }
            self = .goto(key)
        case "history":
            guard Self.only(fields, ["source", "type", "direction"]) else { return nil }
            switch fields["direction"] as? String {
            case "undo": self = .history(undo: true)
            case "redo": self = .history(undo: false)
            default: return nil
            }
        default:
            return nil
        }
    }

    /// `Number.MAX_SAFE_INTEGER`. Larger epochs aren't integers in the page.
    private static let maxSafeInteger = 9_007_199_254_740_991
    private static let computedLimits: [String: Int] = [
        "fontFamily": 120, "fontSize": 12, "fontWeight": 12, "color": 40, "backgroundColor": 40,
        "width": 12, "height": 12, "padding": 12, "gap": 12, "borderRadius": 12, "display": 20,
    ]

    private static func only(_ fields: [String: Any], _ keys: Set<String>) -> Bool {
        fields.keys.allSatisfy(keys.contains)
    }

    private static func dictionary(_ value: Any) -> [String: Any]? {
        if let value = value as? [String: Any] { return value }
        // A `[String: String]` does not cast to `[String: Any]`.
        if let value = value as? [String: String] { return value.reduce(into: [:]) { $0[$1.key] = $1.value } }
        guard let value = value as? NSDictionary else { return nil }
        var result: [String: Any] = [:]
        result.reserveCapacity(value.count)
        for (key, item) in value {
            guard let key = key as? String else { return nil }
            result[key] = item
        }
        return result
    }

    private static func text(_ value: Any?, min: Int = 0, max: Int) -> String? {
        guard let value = value as? String else { return nil }
        let count = value.utf16.count
        guard count >= min, count <= max else { return nil }
        return value
    }

    private static func epoch(_ value: Any?) -> Int? {
        guard let value else { return nil }
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        if let value = value as? Int { return (0...maxSafeInteger).contains(value) ? value : nil }
        if let value = value as? Double {
            guard value >= 0, value <= Double(maxSafeInteger), value == value.rounded(.towardZero) else { return nil }
            return Int(value)
        }
        if let number = value as? NSNumber { return epoch(number.doubleValue) }
        return nil
    }

    private static func computed(_ value: Any?) -> LiveComputed? {
        guard let value, let fields = dictionary(value) else { return nil }
        func read(_ key: String) -> String { fields[key] as? String ?? "" }
        return LiveComputed(
            fontFamily: read("fontFamily"), fontSize: read("fontSize"), fontWeight: read("fontWeight"),
            color: read("color"), backgroundColor: read("backgroundColor"), width: read("width"), height: read("height"),
            padding: read("padding"), gap: read("gap"), borderRadius: read("borderRadius"), display: read("display"))
    }

    /// `computed` is optional. When the frame sends it, it has to match the web schema or the pick is dropped.
    private static func computedOK(_ value: Any?) -> Bool {
        guard let value else { return true }
        guard let fields = dictionary(value), Set(fields.keys) == Set(computedLimits.keys) else { return false }
        return computedLimits.allSatisfy { key, limit in text(fields[key], max: limit) != nil }
    }
}

/// What the page drew for a picked element, read with `getComputedStyle` in the frame. Numbers are plain
/// CSS pixels ("16", "12.5"), colours are `rgb(…)`/`rgba(…)`, and `display` is the CSS display value.
public struct LiveComputed: Equatable, Sendable {
    public var fontFamily: String
    public var fontSize: String
    public var fontWeight: String
    public var color: String
    public var backgroundColor: String
    public var width: String
    public var height: String
    public var padding: String
    public var gap: String
    public var borderRadius: String
    public var display: String

    public init(fontFamily: String = "", fontSize: String = "", fontWeight: String = "", color: String = "",
                backgroundColor: String = "", width: String = "", height: String = "", padding: String = "",
                gap: String = "", borderRadius: String = "", display: String = "") {
        self.fontFamily = fontFamily; self.fontSize = fontSize; self.fontWeight = fontWeight; self.color = color
        self.backgroundColor = backgroundColor; self.width = width; self.height = height; self.padding = padding
        self.gap = gap; self.borderRadius = borderRadius; self.display = display
    }
}
