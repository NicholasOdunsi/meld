import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Waly's pixel speech bubble: types itself out (~40 characters a second), no buttons.
struct WalyBubble: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0

    var body: some View {
        Text(String(text.prefix(reduceMotion ? text.count : shown)))
            .font(OrionFont.ui(size: 13))
            .foregroundStyle(OrionColor.black.color)
            .padding(OrionSpacing.sm)
            .frame(width: 240, alignment: .leading)
            .background(OrionColor.offWhite.color, in: PixelCorners())
            .accessibilityLabel(text)
            .task(id: text) {
                shown = 0
                while shown < text.count, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(25))
                    shown += 1
                }
            }
    }
}

/// A quick note ("Done", "On it.") or the live transcript: one line, fades away.
struct WalyPill: View {
    let text: String
    var isLive = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(text)
            .font(OrionFont.ui(size: 12, weight: isLive ? .regular : .semibold))
            .lineLimit(isLive ? 3 : 1)
            .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
            .padding(.horizontal, OrionSpacing.sm).padding(.vertical, OrionSpacing.xs)
            .frame(maxWidth: 280, alignment: .leading)
            .background(WorkspaceChrome.surface(in: scheme, tint: 0.22), in: Capsule())
            .fixedSize(horizontal: false, vertical: true)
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
