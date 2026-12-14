import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Waly's pixel speech bubble: types itself out (~40 characters a second), no buttons.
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
            .font(OrionFont.ui(size: 13))
            .foregroundStyle(OrionColor.black.color)
            .padding(OrionSpacing.sm)
            .frame(width: 240, alignment: .leading)
            .walySpeechBackground()
            .accessibilityLabel(text)
            .task(id: text) {
                shown = Self.keep(shown: shown, of: typed, for: text)
                typed = text
                while shown < text.count, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(25))
                    shown += 1
                }
            }
    }
}

/// Long jobs that kept going after a new summon. One short line each, beside Waly.
struct WalyJobList: View {
    let jobs: [WalyRunningJob]

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            ForEach(jobs) { job in
                Text(Self.line(job))
                    .font(OrionFont.ui(size: 12))
                    .foregroundStyle(OrionColor.black.color)
                    .lineLimit(2)
                    .padding(.horizontal, OrionSpacing.sm)
                    .padding(.vertical, OrionSpacing.xs)
                    .frame(maxWidth: 220, alignment: .leading)
                    .walySpeechBackground()
                    .accessibilityLabel(Self.line(job))
            }
        }
    }

    /// The first line of the progress text, so the chip stays one compact note.
    static func line(_ job: WalyRunningJob) -> String {
        let progress = job.progress.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
        let trimmed = progress.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? job.title : trimmed
    }
}

/// A quick note ("Done", "On it.") or the live transcript: one line, fades away.
struct WalyPill: View {
    let text: String
    var isLive = false

    var body: some View {
        Text(text)
            .font(OrionFont.ui(size: 12, weight: isLive ? .regular : .semibold))
            .lineLimit(isLive ? 3 : 1)
            .foregroundStyle(OrionColor.black.color)
            .padding(.horizontal, OrionSpacing.sm).padding(.vertical, OrionSpacing.xs)
            .frame(maxWidth: 280, alignment: .leading)
            .fixedSize(horizontal: !isLive, vertical: true)
            .walySpeechBackground()
    }
}

extension View {
    /// Waly's speech style everywhere (bubble, pill, action bubble): off-white pixel card with a dark
    /// pixel outline, so it stays readable over light pages as well as the dark workspace.
    func walySpeechBackground() -> some View {
        background(OrionColor.offWhite.color, in: PixelCorners())
            .overlay(PixelCorners().stroke(OrionColor.black.color.opacity(0.8), lineWidth: 1.5))
            .environment(\.colorScheme, .light)
    }
}

/// Square corners with a one-pixel-step notch, matching the pixel art.
struct PixelCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let notch = min(6, rect.width / 2, rect.height / 2)
        let x = rect.minX, y = rect.minY, right = rect.maxX, bottom = rect.maxY
        var path = Path()
        path.addLines([
            CGPoint(x: x + notch, y: y), CGPoint(x: right - notch, y: y),
            CGPoint(x: right - notch, y: y + notch), CGPoint(x: right, y: y + notch),
            CGPoint(x: right, y: bottom - notch), CGPoint(x: right - notch, y: bottom - notch),
            CGPoint(x: right - notch, y: bottom), CGPoint(x: x + notch, y: bottom),
            CGPoint(x: x + notch, y: bottom - notch), CGPoint(x: x, y: bottom - notch),
            CGPoint(x: x, y: y + notch), CGPoint(x: x + notch, y: y + notch),
        ])
        path.closeSubpath()
        return path
    }
}
