import OrionDesignSystem
import SwiftUI

struct WalyLayer: View {
    let message: WalyMessage?
    @State private var shown = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: OrionSpacing.xs) {
            if let message {
                Text(reduceMotion ? message.text : shown)
                    .font(OrionFont.ui(size: 12))
                    .foregroundStyle(OrionColor.black.color)
                    .padding(OrionSpacing.sm)
                    .frame(width: 220, alignment: .leading)
                    .background(OrionColor.offWhite.color, in: PixelCorners())
                    .accessibilityLabel(message.text)
            }
            if let wand = WorkspaceArt.image(.wand) {
                Image(nsImage: wand)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .frame(width: 30, height: 70)
                    .phaseAnimator([false, true]) { wand, raised in
                        wand.offset(y: raised && !reduceMotion ? -6 : 0)
                            .rotationEffect(.degrees(raised && !reduceMotion ? 3 : 0))
                    } animation: { _ in .easeInOut(duration: 1.6) }
                    .accessibilityLabel("Waly")
            }
        }
        .task(id: message?.text) {
            shown = ""
            guard let message, !reduceMotion else { return }
            for character in message.text {
                guard !Task.isCancelled else { return }
                shown.append(character)
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
    }
}

private struct PixelCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let notch = min(6, rect.width / 2, rect.height / 2)
        let x = rect.minX
        let y = rect.minY
        let right = rect.maxX
        let bottom = rect.maxY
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
