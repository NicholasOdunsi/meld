import OrionAppCore
import OrionDesignSystem
import SwiftUI

enum WorkspaceChrome {
    static let cornerRadius = OrionSpacing.md

    static func surface(in scheme: ColorScheme, tint: Double = 0.07) -> Color {
        OrionColorRole.canvas.resolve(in: scheme)
            .mix(with: OrionColorRole.textPrimary.resolve(in: scheme), by: tint)
    }
}

/// The project tab strip. In a window it shares the transparent title bar with
/// the traffic lights. In full screen it sits below the menu bar, and the
/// panes start under the strip (`WorkspaceTopBarLayout`).
struct WorkspaceProjectHeader: View {
    /// Height of the strip. The title bar and menu bar come from the window
    /// safe area; this is only the bar itself.
    static let height = OrionSpacing.xl

    let frame: FrameModel
    let project: FrameProject
    let isFullScreen: Bool
    @State private var tabHovered = false
    @FocusState private var closeFocused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: OrionSpacing.xxs) {
            navigationButton(.house, title: "Home") { frame.open(.home) }
            HStack(spacing: OrionSpacing.sm) {
                ProjectMark(project: project, revision: frame.logoRevision)
                Text(project.displayName)
                    .font(OrionFont.ui(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isSelected)
                Button { frame.open(.home) } label: {
                    OrionIconView(.x)
                        .padding(OrionSpacing.xxs)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focused($closeFocused)
                .opacity(tabHovered || closeFocused ? 1 : 0.55)
                .help("Close project tab")
                .accessibilityLabel("Close project tab")
            }
            .padding(.leading, OrionSpacing.sm)
            .padding(.trailing, OrionSpacing.xs)
            .frame(height: Self.height)
            .background(WorkspaceChrome.surface(in: scheme, tint: 0.14))
            .onHover { tabHovered = $0 }
            navigationButton(.plus, title: "New Project") { frame.isCreatingProject = true }
            Spacer(minLength: 0)
        }
        .padding(.leading, isFullScreen ? OrionSpacing.xs : OrionSpacing.xxl + OrionSpacing.xl + OrionSpacing.xxs)
        .frame(height: Self.height)
        .background(WorkspaceChrome.surface(in: scheme, tint: 0.23))
    }

    private func navigationButton(_ icon: OrionIcon, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            OrionIconView(icon)
                .frame(width: OrionSpacing.xl, height: OrionSpacing.xl)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}
