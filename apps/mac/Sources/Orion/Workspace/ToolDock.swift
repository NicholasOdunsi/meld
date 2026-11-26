import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The pixel toolbox at the bottom. A gold pip marks open tools; hover shows the letter.
struct ToolDock: View {
    let open: [WorkspaceTool]
    let highlighted: WorkspaceTool?
    let choose: (WorkspaceTool) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: OrionSpacing.lg) {
            ForEach(WorkspaceTool.allCases, id: \.self) { tool in
                DockButton(tool: tool, isOpen: open.contains(tool), isHighlighted: highlighted == tool) { choose(tool) }
            }
        }
        .padding(.horizontal, OrionSpacing.lg)
        .padding(.top, OrionSpacing.xs)
        .padding(.bottom, OrionSpacing.xxs)
        .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: RoundedRectangle(cornerRadius: OrionRadius.large))
    }
}

private struct DockButton: View {
    let tool: WorkspaceTool
    let isOpen: Bool
    let isHighlighted: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: OrionSpacing.xxs) {
                if let art = WorkspaceArt.image(WorkspaceArt.tool(tool)) {
                    Image(nsImage: art).resizable().interpolation(.none).scaledToFit().frame(width: 46, height: 46)
                        .offset(y: hovering || isHighlighted ? -8 : 0)
                        .animation(.snappy(duration: OrionMotion.standard), value: hovering || isHighlighted)
                }
                Rectangle().fill(isOpen ? OrionColor.summerYellow.color : .clear).frame(width: 6, height: 3)
            }
            .overlay(alignment: .topTrailing) {
                Text(String(tool.key).uppercased())
                    .font(OrionFont.ui(size: 9, weight: .bold))
                    .padding(.horizontal, OrionSpacing.xxs)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: OrionRadius.small / 2))
                    .opacity(hovering || isHighlighted ? 1 : 0)
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("\(tool.title) (\(String(tool.key).uppercased()))")
        .accessibilityLabel(tool.title)
    }
}
