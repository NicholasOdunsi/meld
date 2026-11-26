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

    private var focusColor: Color { OrionColorRole.focus.resolve(in: scheme) }

    private var tabColor: Color {
        switch tool {
        case .docs: OrionColor.summerYellow.color
        case .canvas: OrionColor.kryptoniteGreen.color
        case .browser: OrionColor.dayBreakBlue.color
        case .terminal: OrionColor.candyPink.color
        }
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topTrailing) {
                Button(action: close) {
                    PixelIconView(.x)
                        .foregroundStyle(scheme == .dark ? tabColor : OrionColor.black.color)
                        .padding(.horizontal, OrionSpacing.sm)
                        .frame(height: OrionSpacing.lg)
                        .background(
                            WorkspaceChrome.surface(in: scheme, tint: 0.15).mix(with: tabColor, by: 0.16),
                            in: UnevenRoundedRectangle(bottomLeadingRadius: OrionRadius.medium, bottomTrailingRadius: OrionRadius.medium)
                        )
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.trailing, OrionSpacing.md)
                .help("Close \(tool.title)")
                .accessibilityLabel("Close \(tool.title)")
            }
            .background(WorkspaceChrome.surface(in: scheme))
            .clipShape(.rect(cornerRadius: WorkspaceChrome.cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: WorkspaceChrome.cornerRadius)
                    .stroke(focusColor.opacity(max(isFocused ? 0.7 : 0, pulse)), lineWidth: 2)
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
