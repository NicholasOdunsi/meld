import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// A bottom-edge handle with a retractable strip of project tools.
struct WorkspaceToolPalette: View {
    private static let artworkSize = OrionSpacing.xl
    private static let handleHeight = OrionSpacing.lg
    private static let stripHeight = artworkSize + 2 * OrionSpacing.xs

    static func clearance(isExpanded: Bool) -> CGFloat {
        isExpanded ? handleHeight + OrionSpacing.xxs + stripHeight : handleHeight
    }

    @Binding var isExpanded: Bool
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
        VStack(spacing: OrionSpacing.xxs) {
            if isExpanded {
                toolStrip
                    .transition(reduceMotion ? .identity : .offset(y: OrionSpacing.xs).combined(with: .opacity))
            }
            handle
        }
    }

    private var handle: some View {
        let title = isExpanded ? "Hide workspace tools" : "Show workspace tools"
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: OrionMotion.standard)) {
                isExpanded.toggle()
            }
        } label: {
            PixelIconView(.caretDown)
                .rotationEffect(.degrees(isExpanded ? 0 : 180))
                .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
                .frame(width: OrionSpacing.xxl + OrionSpacing.xs, height: Self.handleHeight)
                .background(WorkspaceChrome.surface(in: scheme, tint: 0.16), in: PaletteHandleShape())
                .contentShape(PaletteHandleShape())
        }
        .buttonStyle(ToolPressStyle())
        .accessibilityLabel(title)
        .help(title)
    }

    private var toolStrip: some View {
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
        .background(WorkspaceChrome.surface(in: scheme, tint: 0.14),
                    in: .rect(cornerRadius: OrionRadius.medium))
        .clipShape(.rect(cornerRadius: OrionRadius.medium))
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

private struct PaletteHandleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let shoulder = min(rect.width / 4, OrionSpacing.sm)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addCurve(to: CGPoint(x: rect.minX + shoulder, y: rect.minY),
                      control1: CGPoint(x: rect.minX + shoulder * 0.72, y: rect.maxY),
                      control2: CGPoint(x: rect.minX + shoulder * 0.35, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - shoulder, y: rect.minY))
        path.addCurve(to: CGPoint(x: rect.maxX, y: rect.maxY),
                      control1: CGPoint(x: rect.maxX - shoulder * 0.35, y: rect.minY),
                      control2: CGPoint(x: rect.maxX - shoulder * 0.72, y: rect.maxY))
        path.closeSubpath()
        return path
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
