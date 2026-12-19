/// Waly's nine states (spec table) and the only moves allowed between them.
public enum WalyState: String, CaseIterable, Sendable {
    case resting, summoned, listening, pointing, thinking, working, needsYou, didntCatch, done

    public enum Event: Equatable, Sendable {
        case tap, ready, dragBegan, dragEnded, cancel, nothingHeard, working, needsYou, done, stuck, timeout
    }

    /// The next state, or nil when the event doesn't apply (callers ignore it).
    public func next(_ event: Event) -> WalyState? {
        switch (self, event) {
        case (.resting, .tap), (.thinking, .tap), (.working, .tap), (.needsYou, .tap), (.didntCatch, .tap), (.done, .tap): .summoned
        case (.summoned, .ready), (.pointing, .dragEnded): .listening
        case (.summoned, .tap), (.listening, .tap), (.pointing, .tap): .thinking
        // Ink may start while the microphone is still opening, so a quick circle is never lost.
        case (.listening, .dragBegan), (.summoned, .dragBegan): .pointing
        case (.summoned, .cancel), (.listening, .cancel), (.pointing, .cancel), (.thinking, .cancel),
             (.working, .cancel), (.needsYou, .cancel), (.didntCatch, .cancel), (.done, .cancel),
             (.didntCatch, .timeout), (.done, .timeout): .resting
        case (.thinking, .working), (.needsYou, .working), (.done, .working): .working
        case (.summoned, .needsYou), (.pointing, .needsYou), (.thinking, .needsYou), (.working, .needsYou): .needsYou
        case (.listening, .nothingHeard), (.thinking, .nothingHeard), (.thinking, .stuck), (.working, .stuck),
             (.needsYou, .stuck): .didntCatch
        case (.thinking, .done), (.working, .done), (.needsYou, .done): .done
        default: nil
        }
    }

    public var timeout: Duration? {
        switch self {
        case .done: .seconds(2)
        case .didntCatch: .seconds(3)
        default: nil
        }
    }

    /// Microphone open: Bloom follows your cursor.
    public var isListening: Bool { [.summoned, .listening, .pointing].contains(self) }
    public var isVisible: Bool { self != .resting }
}
