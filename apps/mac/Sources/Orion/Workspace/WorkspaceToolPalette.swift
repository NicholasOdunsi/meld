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

    var body: some View {
        HStack(spacing: OrionSpacing.xs) {
            ForEach(WorkspaceTool.available, id: \.self) { tool in
                let isOpen = open.contains(tool)
                let shortcut = String(tool.key).uppercased()
                Button { choose(tool) } label: {
                    icon(tool)
                        .offset(y: tool == .docs ? OrionSpacing.xs : 0)
                        .padding(OrionSpacing.xxs)
                        .background {
                            if isOpen || highlighted == tool {
                                RoundedRectangle(cornerRadius: OrionRadius.small)
                                    .fill(WorkspaceChrome.surface(in: scheme, tint: 0.23))
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("\(tool.title) (\(shortcut))")
                .accessibilityLabel(tool.title)
                .accessibilityAddTraits(isOpen ? .isSelected : [])
                .simultaneousGesture(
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
        .background(WorkspaceChrome.surface(in: scheme, tint: 0.13),
                    in: .rect(cornerRadius: WorkspaceChrome.cornerRadius))
        .clipShape(.rect(cornerRadius: WorkspaceChrome.cornerRadius))
        .shadow(color: OrionColor.black.color.opacity(0.45), radius: OrionSpacing.sm, y: OrionSpacing.xxs)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Workspace tools")
    }

    private func icon(_ tool: WorkspaceTool) -> some View {
        Group {
            if let art = WorkspaceArt.image(WorkspaceArt.tool(tool)) {
                Image(nsImage: art)
                    .renderingMode(tool == .docs ? .template : .original)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
            }
        }
        .frame(width: Self.artworkSize, height: Self.artworkSize)
        .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
    }
}

struct WorkspaceToolDrag {
    static let coordinateSpace = "workspaceToolDrag"
    let tool: WorkspaceTool
    let location: CGPoint
}
