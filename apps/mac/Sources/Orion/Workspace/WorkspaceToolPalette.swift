import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The floating workspace palette. Each button invokes a tool in the current project.
struct WorkspaceToolPalette: View {
    private static let artworkSize = OrionSpacing.xl
    static let bottomInset = OrionSpacing.lg
    static let clearance = artworkSize + 2 * OrionSpacing.xs + bottomInset

    let open: [WorkspaceTool]
    let highlighted: WorkspaceTool?
    let choose: (WorkspaceTool) -> Void
    let moveDrag: (WorkspaceToolDrag?) -> Void
    let endDrag: (WorkspaceTool, CGPoint) -> Void
    @Environment(\.colorScheme) private var scheme
    @GestureState private var isDragging = false
    @State private var hoveredTool: WorkspaceTool?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: OrionSpacing.xs) {
            ForEach(WorkspaceTool.available, id: \.self) { tool in
                let isOpen = open.contains(tool)
                let shortcut = String(tool.key).uppercased()
                Button { choose(tool) } label: {
                    icon(tool)
                        .offset(y: tool == .docs ? OrionSpacing.xs : (hoveredTool == tool && !reduceMotion ? -2 : 0))
                        .padding(OrionSpacing.xxs)
                        .background {
                            if isOpen || highlighted == tool || hoveredTool == tool {
                                RoundedRectangle(cornerRadius: OrionRadius.small)
                                    .fill(WorkspaceChrome.surface(in: scheme, tint: hoveredTool == tool ? 0.28 : 0.21))
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(ToolPressStyle())
                .onHover { hovering in
                    if hovering { hoveredTool = tool }
                    else if hoveredTool == tool { hoveredTool = nil }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: OrionMotion.quick), value: hoveredTool)
                .help("\(tool.title) (\(shortcut))")
                .accessibilityLabel(tool.title)
                .accessibilityAddTraits(isOpen ? .isSelected : [])
                .highPriorityGesture(
                    DragGesture(minimumDistance: OrionSpacing.xxs, coordinateSpace: .named(WorkspaceToolDrag.coordinateSpace))
                        .updating($isDragging) { _, dragging, _ in dragging = true }
                        .onChanged { moveDrag(WorkspaceToolDrag(tool: tool, location: $0.location)) }
                        .onEnded { endDrag(tool, $0.location) }
                )
            }
        }
        .onChange(of: isDragging) { _, dragging in
            if !dragging { moveDrag(nil) }
        }
        .padding(.vertical, OrionSpacing.xxs)
        .padding(.horizontal, OrionSpacing.xs)
        .background {
            let shape = RoundedRectangle(cornerRadius: WorkspaceChrome.cornerRadius)
            shape.fill(
                LinearGradient(
                    colors: [WorkspaceChrome.surface(in: scheme, tint: 0.18), WorkspaceChrome.surface(in: scheme, tint: 0.11)],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .overlay(shape.strokeBorder(OrionColorRole.textPrimary.resolve(in: scheme).opacity(0.13)))
        }
        .clipShape(.rect(cornerRadius: WorkspaceChrome.cornerRadius))
        .shadow(color: OrionColor.black.color.opacity(0.45), radius: OrionSpacing.sm, y: OrionSpacing.xxs)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Workspace tools")
    }

    private func icon(_ tool: WorkspaceTool) -> some View {
        Color.clear
            .frame(width: Self.artworkSize, height: Self.artworkSize)
            .overlay {
                if let art = WorkspaceArt.image(WorkspaceArt.tool(tool)) {
                    let size = Self.artworkSize + (tool == .docs ? OrionSpacing.xs : 0)
                    Image(nsImage: art)
                        .resizable()
                        .interpolation(.none)
                        .scaledToFit()
                        .frame(width: size, height: size)
                        .allowsHitTesting(false)
                }
            }
    }
}

private struct ToolPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.10 : 0)
    }
}

struct WorkspaceToolDrag {
    static let coordinateSpace = "workspaceToolDrag"
    let tool: WorkspaceTool
    let location: CGPoint
}
