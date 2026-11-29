import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// A floating strip that contracts to the Orion mark.
struct WorkspaceToolPalette: View {
    private static let buttonSize = OrionSpacing.xl
    /// Shared height for the shortcut badge and the divider so they share one center line with the labels.
    private static let markerHeight = OrionSpacing.md
    private static let height = buttonSize + 2 * OrionSpacing.xxs
    static let bottomInset = OrionSpacing.md
    static let overlayHeight = height + bottomInset

    @Binding var isExpanded: Bool
    let open: [WorkspaceTool]
    let choose: (WorkspaceTool) -> Void
    let moveDrag: (WorkspaceToolDrag?) -> Void
    let endDrag: (WorkspaceTool, CGPoint) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isDragging = false
    @State private var hoveredTool: WorkspaceTool?
    @State private var expandedWidth: CGFloat?

    var body: some View {
        ZStack {
            if isExpanded {
                toolStrip
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { expandedWidth = $0 }
                    .transition(contentTransition)
            } else {
                toggle(title: "Show workspace tools") {
                    OrionLogo(form: .mark, decorative: true)
                        .frame(width: OrionSpacing.lg, height: OrionSpacing.lg)
                }
                .transition(contentTransition)
            }
        }
        .frame(width: isExpanded ? expandedWidth : OrionSpacing.xxl, height: Self.height)
        .background(WorkspaceChrome.surface(in: scheme, tint: 0.14))
        .clipShape(.rect(cornerRadius: isExpanded ? OrionRadius.medium : WorkspaceChrome.cornerRadius))
        .shadow(color: OrionColor.black.color.opacity(0.28), radius: OrionSpacing.xs, y: OrionSpacing.xxs)
    }

    private var contentTransition: AnyTransition {
        reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.82))
    }

    private var toolStrip: some View {
        HStack(alignment: .center, spacing: OrionSpacing.xxs) {
            ForEach(WorkspaceTool.available, id: \.self) { tool in
                let isOpen = open.contains(tool)
                let isHovered = hoveredTool == tool
                let shortcut = String(tool.key).uppercased()
                Button { choose(tool) } label: {
                    HStack(alignment: .center, spacing: OrionSpacing.xs) {
                        WorkspaceToolGlyph(tool: tool)
                        Text(tool.title)
                            .font(OrionFont.ui(size: 12, weight: .regular))
                            .lineLimit(1)
                        Text(shortcut)
                            .font(OrionFont.ui(size: 12, weight: .regular))
                            .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                            .frame(width: OrionSpacing.md, height: Self.markerHeight, alignment: .center)
                            .background(WorkspaceChrome.surface(in: scheme, tint: 0.25),
                                        in: .rect(cornerRadius: OrionRadius.small / 2))
                            .offset(y: 1)
                    }
                    .foregroundStyle(isOpen || isHovered ? OrionColorRole.textPrimary.resolve(in: scheme)
                                     : OrionColorRole.textSecondary.resolve(in: scheme))
                    .padding(.horizontal, OrionSpacing.xs)
                    .frame(height: Self.buttonSize, alignment: .center)
                    .background(
                        isOpen || isHovered ? WorkspaceChrome.surface(in: scheme, tint: isHovered ? 0.27 : 0.22) : .clear,
                        in: .rect(cornerRadius: OrionRadius.small)
                    )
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
                .accessibilityHint("Shortcut: \(shortcut)")
                .accessibilityAddTraits(isOpen ? .isSelected : [])
                .highPriorityGesture(
                    DragGesture(minimumDistance: OrionSpacing.xxs, coordinateSpace: .named(WorkspaceToolDrag.coordinateSpace))
                        .updating($isDragging) { _, dragging, _ in dragging = true }
                        .onChanged { moveDrag(WorkspaceToolDrag(tool: tool, location: $0.location)) }
                        .onEnded { endDrag(tool, $0.location) }
                )
            }
            Rectangle()
                .fill(OrionColorRole.border.resolve(in: scheme))
                .frame(width: 1, height: Self.markerHeight)
                .accessibilityHidden(true)
            toggle(title: "Hide workspace tools") {
                PixelIconView(.x, weight: .regular)
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            }
        }
        .padding(.horizontal, OrionSpacing.xs)
        .onChange(of: isDragging) { _, dragging in
            if !dragging { moveDrag(nil) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Workspace tools")
    }

    private func toggle<Label: View>(title: String, @ViewBuilder label: () -> Label) -> some View {
        Button {
            hoveredTool = nil
            withAnimation(reduceMotion ? nil : .snappy(duration: OrionMotion.standard)) {
                isExpanded.toggle()
            }
        } label: {
            label()
                .frame(width: isExpanded ? Self.buttonSize : OrionSpacing.xxl, height: Self.height)
                .contentShape(.rect)
        }
        .buttonStyle(ToolPressStyle())
        .accessibilityLabel(title)
        .help(title)
    }
}

struct WorkspaceToolGlyph: View {
    let tool: WorkspaceTool

    var body: some View {
        PixelIconView(icon, weight: .regular)
    }

    private var icon: OrionIcon {
        switch tool {
        case .docs: .fileArrowUp
        case .canvas: .palette
        case .browser: .globe
        case .terminal: .dotsThree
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
