import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Frames the tool surface with a close control and a focus indicator.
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
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topTrailing) {
                Button(action: close) { PixelIconView(.x) }
                    .buttonStyle(.plain)
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .padding(OrionSpacing.xs)
                        .background(OrionColorRole.surface.resolve(in: scheme), in: .rect(cornerRadius: OrionRadius.small))
                        .padding(OrionSpacing.xxs)
                        .help("Close \(tool.title)")
                        .accessibilityLabel("Close \(tool.title)")
                }
            .background(OrionColorRole.surface.resolve(in: scheme))
            .clipShape(RoundedRectangle(cornerRadius: OrionRadius.large))
            .overlay {
                RoundedRectangle(cornerRadius: OrionRadius.large)
                    .stroke(gold.opacity(max(isFocused ? 0.7 : 0, pulse)), lineWidth: 2)
                    .animation(.easeOut(duration: OrionMotion.standard), value: isFocused)
                    .allowsHitTesting(false)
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
