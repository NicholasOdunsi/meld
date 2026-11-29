import Foundation

/// Cleans a Build's reply down to the answer Waly shows in its bubble.
public enum WalyExplanation {
    private static let narration = ["I’ll ", "I'll ", "I’m ", "I'm ", "Let me ", "Let’s ", "Let's "]
    static let limit = 520

    public static func text(from reply: String?) -> String? {
        guard let reply else { return nil }
        var paragraphs = reply.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        // Drop "I'll read the repo first" lead-ins while a real answer remains.
        while paragraphs.count > 1, let first = paragraphs.first, narration.contains(where: first.hasPrefix) {
            paragraphs.removeFirst()
        }
        guard !paragraphs.isEmpty else { return nil }
        let joined = paragraphs.joined(separator: "\n\n")
        guard joined.count > limit else { return joined }
        let cut = joined.prefix(limit)
        let end = cut.lastIndex(where: { ". ".contains($0) }) ?? cut.endIndex
        return String(cut[..<end]).trimmingCharacters(in: .whitespaces) + "…"
    }
}
