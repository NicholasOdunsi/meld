import OrionDesignSystem
import SwiftUI

/// Waly's reply inside the capsule: types itself out (~40 characters a second), no buttons.
struct WalyBubble: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0
    /// The text `shown` counts into, so an update can keep what's already on screen.
    @State private var typed = ""

    /// How much of `new` to show at once. An update to a finished bubble (a timer tick: same
    /// start, new ending) appears whole; a different reply types itself out from the start.
    static func keep(shown: Int, of old: String, for new: String) -> Int {
        let prefix = zip(old, new).prefix { $0 == $1 }.count
        guard !old.isEmpty, prefix >= min(8, new.count) else { return 0 } // a different reply
        return shown >= old.count ? new.count : min(shown, prefix)
    }

    var body: some View {
        Text(String(text.prefix(reduceMotion ? text.count : shown)))
            .accessibilityLabel(text)
            .task(id: text) {
                shown = Self.keep(shown: shown, of: typed, for: text)
                typed = text
                guard !reduceMotion else { return }
                while shown < text.count, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(25))
                    shown += 1
                }
            }
    }
}

extension View {
    func walySpeechBackground() -> some View {
        background(OrionColor.offWhite.color, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(OrionColor.black.color.opacity(0.2)))
            .environment(\.colorScheme, .light)
    }
}
