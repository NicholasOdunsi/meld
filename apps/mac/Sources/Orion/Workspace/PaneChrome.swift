import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// A pane's header (art, title, shortcut letter, close) around its content,
/// with a soft gold ring while focused and a gold pulse when flashed.
struct PaneChrome<Content: View>: View {
    let tool: WorkspaceTool
    let isFocused: Bool
    let isFlashing: Bool
    let close: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme
    @State private var pulse = 0.0

    private var gold: Color { OrionColor.summerYellow.color }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: OrionSpacing.xs) {
                if let art = WorkspaceArt.image(WorkspaceArt.tool(tool)) {
                    Image(nsImage: art).resizable().interpolation(.none).scaledToFit().frame(width: 16, height: 16)
                }
                Text(tool.title).font(OrionFont.ui(size: 12, weight: .semibold))
                Text(String(tool.key).uppercased())
                    .font(OrionFont.ui(size: 10, weight: .semibold))
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .padding(.horizontal, OrionSpacing.xxs)
                    .overlay(RoundedRectangle(cornerRadius: OrionRadius.small / 2)
                        .stroke(OrionColorRole.border.resolve(in: scheme)))
                Spacer()
                Button(action: close) { PixelIconView(.x) }
                    .buttonStyle(.plain)
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .accessibilityLabel("Close \(tool.title)")
            }
            .padding(.horizontal, OrionSpacing.sm)
            .frame(height: 34)
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OrionColorRole.surface.resolve(in: scheme))
        .clipShape(RoundedRectangle(cornerRadius: OrionRadius.medium))
        .overlay {
            RoundedRectangle(cornerRadius: OrionRadius.medium)
                .stroke(gold.opacity(max(isFocused ? 0.7 : 0, pulse)), lineWidth: 2)
                .animation(.easeOut(duration: OrionMotion.standard), value: isFocused)
        }
        .onChange(of: isFlashing) { _, flashing in
            guard flashing else { return }
            Task { @MainActor in
                for _ in 0..<3 {
                    withAnimation(.easeInOut(duration: 0.12)) { pulse = 1 }
                    try? await Task.sleep(for: .milliseconds(120))
                    withAnimation(.easeInOut(duration: 0.12)) { pulse = 0 }
                    try? await Task.sleep(for: .milliseconds(120))
                }
            }
        }
    }
}
