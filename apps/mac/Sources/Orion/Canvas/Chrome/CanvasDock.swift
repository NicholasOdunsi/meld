import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The tool column down the left edge of the board.
struct CanvasDock: View {
    let store: BoardStore
    /// Task 1.14 opens the picture picker. The image button also selects the image tool.
    let onImage: () -> Void
    /// Opens the paste-code sheet. This button is not a drawing tool.
    var onCode: () -> Void = {}
    /// Plays the app from its first screen, in that flow's card. Hidden when the board has no such flow.
    var onPlayApp: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @State private var shapesOpen = false
    @State private var lastShape: BoardTool = .rectangle

    var body: some View {
        VStack(spacing: OrionSpacing.xxs) {
            DockButton(icon: CanvasIcons.icon(for: .select), label: CanvasIcons.tooltip(.select), active: store.tool == .select) {
                choose(.select)
            }
            DockButton(icon: CanvasIcons.icon(for: .hand), label: CanvasIcons.tooltip(.hand), active: store.tool == .hand) {
                choose(.hand)
            }
            DockDivider()
            DockButton(icon: CanvasIcons.icon(for: .frame), label: CanvasIcons.tooltip(.frame), active: store.tool == .frame) {
                choose(.frame)
            }
            DockButton(icon: CanvasIcons.icon(for: .pen), label: CanvasIcons.tooltip(.pen), active: store.tool == .pen) {
                choose(.pen)
            }
            DockButton(icon: CanvasIcons.icon(for: displayedShape), label: "Shapes", active: store.tool.isShape) {
                shapesOpen.toggle()
            }
            .popover(isPresented: $shapesOpen, arrowEdge: .trailing) {
                ShapeMenu(active: store.tool) { tool in
                    lastShape = tool
                    store.tool = tool
                    shapesOpen = false
                }
                .presentationBackground(WorkspaceChrome.surface(in: scheme))
            }
            DockButton(icon: CanvasIcons.icon(for: .text), label: CanvasIcons.tooltip(.text), active: store.tool == .text) {
                choose(.text)
            }
            DockButton(icon: CanvasIcons.icon(for: .image), label: CanvasIcons.tooltip(.image), active: store.tool == .image) {
                choose(.image)
            }
            DockButton(icon: .code, label: "Paste code", active: false) {
                onCode()
            }
            if let onPlayApp {
                DockDivider()
                DockButton(icon: .play, label: "Play whole app", active: false, action: onPlayApp)
            }
            DockButton(icon: CanvasIcons.icon(for: .eraser), label: CanvasIcons.tooltip(.eraser), active: store.tool == .eraser) {
                choose(.eraser)
            }
        }
        .padding(OrionSpacing.xs)
        .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
        .background(WorkspaceChrome.surface(in: scheme), in: .rect(cornerRadius: OrionRadius.medium))
        .overlay {
            RoundedRectangle(cornerRadius: OrionRadius.medium)
                .strokeBorder(OrionColorRole.border.resolve(in: scheme))
        }
        .onChange(of: store.tool, initial: true) { _, tool in
            if tool.isShape { lastShape = tool }
        }
    }

    private var displayedShape: BoardTool {
        store.tool.isShape ? store.tool : lastShape
    }

    private func choose(_ tool: BoardTool) {
        store.tool = tool
        if tool == .image { onImage() }
    }
}

private enum CanvasIcons {
    static func tooltip(_ tool: BoardTool) -> String {
        "\(tool.label) (\(tool.shortcut))"
    }

    static func icon(for tool: BoardTool) -> OrionIcon {
        switch tool {
        case .select: .cursor
        case .hand: .hand
        case .frame: .frameCorners
        case .pen: .pencil
        case .rectangle: .square
        case .ellipse: .circle
        case .triangle: .triangle
        case .diamond: .diamond
        case .line: .lineSegment
        case .arrow: .arrowUpRight
        case .text: .textT
        case .image: .image
        case .eraser: .eraser
        }
    }
}

private struct DockDivider: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Rectangle()
            .fill(OrionColorRole.border.resolve(in: scheme))
            .frame(width: OrionSpacing.lg, height: 1)
    }
}

private struct DockButton: View {
    let icon: OrionIcon
    let label: String
    let active: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Label {
                Text(label)
            } icon: {
                OrionIconView(icon)
            }
            .labelStyle(.iconOnly)
            .frame(width: OrionSpacing.xl, height: OrionSpacing.xl)
            .background(background, in: .rect(cornerRadius: OrionRadius.small))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityAddTraits(active ? .isSelected : [])
        .onHover { hovered = $0 }
    }

    private var background: Color {
        if active {
            OrionColorRole.selection.resolve(in: scheme).opacity(0.18)
        } else if hovered {
            OrionColorRole.surfaceStrong.resolve(in: scheme)
        } else {
            Color.clear
        }
    }
}

private struct ShapeMenu: View {
    let active: BoardTool
    let choose: (BoardTool) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xxs) {
            ForEach(BoardTool.shapeTools, id: \.self) { tool in
                ShapeChoice(tool: tool, active: active == tool) { choose(tool) }
            }
        }
        .padding(OrionSpacing.xs)
        .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
    }
}

private struct ShapeChoice: View {
    let tool: BoardTool
    let active: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: OrionSpacing.xs) {
                OrionIconView(CanvasIcons.icon(for: tool))
                Text(CanvasIcons.tooltip(tool))
                    .font(OrionFont.ui(size: 13))
            }
            .padding(.horizontal, OrionSpacing.xs)
            .frame(maxWidth: .infinity, minHeight: OrionSpacing.xl, alignment: .leading)
            .background(background, in: .rect(cornerRadius: OrionRadius.small))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(CanvasIcons.tooltip(tool))
        .accessibilityLabel(CanvasIcons.tooltip(tool))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var background: Color {
        if active {
            OrionColorRole.selection.resolve(in: scheme).opacity(0.18)
        } else {
            Color.clear
        }
    }
}
