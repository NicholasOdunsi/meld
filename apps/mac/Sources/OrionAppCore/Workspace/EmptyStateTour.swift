/// The empty workspace's keyboard: one key lights up at a time with a line explaining it.
public enum EmptyStateTour {
    public struct Step: Equatable, Sendable {
        public let keyLabel: String
        public let keyID: String
        public let title: String
        public let detail: String
        public let tool: WorkspaceTool?
    }

    public static let interval: Double = 2.3

    public static let steps: [Step] = [
        Step(keyLabel: "⌥", keyID: "option", title: "Summon Waly",
             detail: "Tap Option, then talk. Waly becomes your cursor, so you can point while you speak. Tap again to send.",
             tool: nil),
        Step(keyLabel: "D", keyID: "d", title: "Docs", detail: "Write, or drop a file to read it", tool: .docs),
        Step(keyLabel: "C", keyID: "c", title: "Canvas", detail: "Draw and design screens", tool: .canvas),
        Step(keyLabel: "O", keyID: "o", title: "Browser", detail: "Open any website or your running app", tool: .browser),
        Step(keyLabel: "T", keyID: "t", title: "Terminal", detail: "Run commands and code", tool: .terminal),
    ]

    /// Reduce Motion holds the first step still.
    public static func step(atElapsed elapsed: Double, reduceMotion: Bool) -> Step {
        guard !reduceMotion, elapsed > 0 else { return steps[0] }
        return steps[Int(elapsed / interval) % steps.count]
    }
}
