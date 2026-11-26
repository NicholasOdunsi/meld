import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The floating workspace palette. Each button invokes a tool in the current project.
struct WorkspaceToolPalette: View {
    private static let artworkSize = OrionSpacing.lg
    static let bottomInset = OrionSpacing.lg
    static let clearance = artworkSize + 2 * OrionSpacing.xxs + bottomInset

    let open: [WorkspaceTool]
    let highlighted: WorkspaceTool?
    let choose: (WorkspaceTool) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: OrionSpacing.xxs) {
            ForEach(WorkspaceTool.allCases, id: \.self) { tool in
                let isOpen = open.contains(tool)
                let isHighlighted = highlighted == tool
                let shortcut = String(tool.key).uppercased()
                Button { choose(tool) } label: {
                    let artwork: WorkspaceArt = tool == .docs && (isOpen || isHighlighted)
                        ? .docsSelected : WorkspaceArt.tool(tool)
                    if let art = WorkspaceArt.image(artwork) {
                        Image(nsImage: art)
                            .resizable()
                            .interpolation(.none)
                            .scaledToFit()
                            .frame(width: Self.artworkSize, height: Self.artworkSize)
                            .padding(.horizontal, OrionSpacing.xxs)
                            .padding(.vertical, OrionSpacing.xxs)
                            .background {
                                if tool != .docs && (isOpen || isHighlighted) {
                                    RoundedRectangle(cornerRadius: OrionRadius.small)
                                        .fill(OrionColorRole.surface.resolve(in: scheme))
                                }
                            }
                            .contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                .help("\(tool.title) (\(shortcut))")
                .accessibilityLabel(tool.title)
                .accessibilityAddTraits(isOpen ? .isSelected : [])
            }
        }
        .padding(.horizontal, OrionSpacing.xs)
        .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .rect(cornerRadius: OrionRadius.large))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Workspace tools")
    }
}
