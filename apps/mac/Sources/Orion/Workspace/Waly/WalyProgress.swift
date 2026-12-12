import Foundation

/// What Waly's bubble says while a long job runs, so it's clear the AI is still working.
enum WalyProgress {
    /// "Designing Settings… 1:23" plus what to expect. The timer appears after 5 s.
    static func text(_ action: String, elapsed: Duration, typical: String) -> String {
        let seconds = max(0, Int(elapsed.components.seconds))
        let timer = seconds < 5 ? "" : String(format: " %d:%02d", seconds / 60, seconds % 60)
        return "\(action)\(timer)\nThis usually takes \(typical). You can keep working."
    }
}
