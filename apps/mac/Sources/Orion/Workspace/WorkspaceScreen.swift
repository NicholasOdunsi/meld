import OrionAppCore
import OrionDesignSystem
import SwiftUI
import WebKit

/// A project's workspace: up to four tool panes over a dotted surface, the
/// pixel toolbox, and Waly. Replaces the chat screen (Classic view keeps it).
struct WorkspaceScreen: View {
    @Bindable var frame: FrameModel
    let webView: WKWebView
    @FocusState private var rootFocused: Bool
    @State private var tourTool: WorkspaceTool?
    @Environment(\.colorScheme) private var scheme

    private var model: WorkspaceModel? { frame.currentProject.map { frame.workspace(for: $0.id) } }

    var body: some View {
        if let model {
            content(model)
        }
    }

    private func content(_ model: WorkspaceModel) -> some View {
        ZStack(alignment: .bottom) {
            // Keeps the app's one web view mounted: its frame bridge feeds the sidebar.
            WebViewHost(webView: webView)
                .frame(width: 0, height: 0)
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            DottedBackground()
                .contentShape(.rect)
                .onTapGesture { model.clearFocus(); rootFocused = true }
            GeometryReader { geometry in
                let rects = PaneLayout.frames(count: model.panes.tools.count, in: geometry.size, gap: OrionSpacing.xs)
                ZStack(alignment: .topLeading) {
                    if model.panes.tools.isEmpty {
                        EmptyStateKeyboard { tourTool = $0.tool }
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    }
                    ForEach(Array(model.panes.tools.enumerated()), id: \.element) { index, tool in
                        let rect = rects[index]
                        PaneChrome(tool: tool, isFocused: model.focused == tool, isFlashing: model.flashing == tool,
                                   close: { model.close(tool) }) {
                            paneContent(tool, model: model)
                        }
                        .simultaneousGesture(TapGesture().onEnded { model.focused = tool })
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    }
                }
                .animation(.snappy(duration: OrionMotion.standard), value: model.panes.tools)
            }
            .padding(OrionSpacing.md)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ToolDock(open: model.panes.tools, highlighted: model.panes.tools.isEmpty ? tourTool : nil) { model.request($0) }
                .padding(.bottom, OrionSpacing.md)
        }
        .font(OrionFont.ui(size: 13))
        .focusable()
        .focused($rootFocused)
        .focusEffectDisabled()
        .onAppear { rootFocused = true }
        .onKeyPress(phases: .down) { press in
            if press.key == .escape { model.clearFocus(); rootFocused = true; return .handled }
            guard let character = press.characters.first,
                  let tool = WorkspacePanes.shortcut(key: character,
                                                     commandOrControl: press.modifiers.contains(.command) || press.modifiers.contains(.control),
                                                     focusedPane: model.focused)
            else { return .ignored }
            model.request(tool)
            return .handled
        }
    }

    /// Tasks 5–8 replace each placeholder with the real pane.
    @ViewBuilder
    func paneContent(_ tool: WorkspaceTool, model: WorkspaceModel) -> some View {
        switch tool {
        case .docs:
            DocsPane(projectID: frame.currentProject?.id ?? "",
                     droppedFile: Binding(get: { model.droppedFile }, set: { model.droppedFile = $0 }))
        case .browser:
            BrowserPane(url: Binding(get: { model.browserURL }, set: { model.browserURL = $0 }))
        case .canvas, .terminal:
            Text(tool.title).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The dotted surface from the mockups (22 pt grid, faint dots). Colour only, no shadows.
struct DottedBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Canvas { context, size in
            let dot = OrionColorRole.border.resolve(in: scheme).opacity(0.5)
            var y: CGFloat = OrionSpacing.xs
            while y < size.height {
                var x: CGFloat = OrionSpacing.xs
                while x < size.width {
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 2, height: 2)), with: .color(dot))
                    x += 22
                }
                y += 22
            }
        }
        .background(OrionColorRole.canvas.resolve(in: scheme))
        .accessibilityHidden(true)
    }
}
