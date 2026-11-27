import Foundation

/// How Waly shows an agent message: a typing bubble for questions and needs-you,
/// a short fading pill for everything else.
public struct WalyReply: Equatable, Sendable {
    public enum Style: Equatable, Sendable { case bubble, pill }
    public static let maxPillLength = 60

    public let text: String
    public let style: Style

    public init(text: String, style: Style) {
        self.text = text
        self.style = style
    }

    public static func pill(_ text: String) -> WalyReply { WalyReply(text: text, style: .pill) }

    /// Star status first; "ends with ?" only as the fallback.
    public static func classify(_ text: String, status: StreamStar.Status?) -> WalyReply {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if status == .needs_you || trimmed.hasSuffix("?") { return WalyReply(text: trimmed, style: .bubble) }
        guard !trimmed.isEmpty else { return .pill("Done") }
        return .pill(shorten(firstSentence(trimmed)))
    }

    static func firstSentence(_ text: String) -> String {
        let line = text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? text
        var previous: Character?
        for index in line.indices {
            let character = line[index]
            if let previous, ".!?".contains(previous), character == " " {
                return String(line[..<index])
            }
            previous = character
        }
        return line
    }

    static func shorten(_ text: String) -> String {
        guard text.count > maxPillLength else { return text }
        return String(text.prefix(maxPillLength - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
}
