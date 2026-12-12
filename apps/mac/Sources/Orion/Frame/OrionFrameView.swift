import OrionAppCore
import SwiftUI

/// The Orion window: a native sidebar column and a detail column. The sidebar
/// toggle lives in the real window toolbar so it shares the traffic-light line.
struct OrionFrameView<Content: View>: View {
    @Bindable var frame: FrameModel
    @ViewBuilder let content: Content
    /// Whole-window width, so the toolbar can follow the side panel's width.
    @State private var windowWidth: Double = 0
    /// The detail column's real width (the window minus whatever sidebar is
    /// showing). The project screen splits this same width with the same
    /// `DetailSplit`, so the divider drawn here sits exactly on its boundary.
    @State private var detailWidth: Double = 0
    /// Full screen has no traffic lights, so the header can sit next to the
    /// sidebar toggle instead of leaving their space empty.
    /// True after the window has entered full screen, and false as leaving
    /// starts, so the tab bar doesn't jump while the title bar grows back.
    @State private var isFullScreen = false
    /// Top safe area from the window: title bar, or the menu bar in full screen.
    @State private var topSafeArea: CGFloat = 0
    @State private var didMeasureSafeArea = false
    /// How far the menu bar and the full-screen traffic lights cover the window.
    /// Zero while that chrome is hidden.
    @State private var fullscreenChrome: CGFloat = 0

    var body: some View {
        HStack(spacing: 0) {
            if frame.showsSidebar {
                sidebar
                    .frame(width: FrameMetrics.sidebarWidth)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                // Faint rule so the glass columns still read as separate.
                Rectangle()
                    .fill(.primary.opacity(FrameMetrics.columnDividerOpacity))
                    .frame(width: FrameMetrics.columnDividerWidth)
                    .ignoresSafeArea()
            }
            detail
                .onGeometryChange(for: Double.self) { $0.size.width } action: { detailWidth = $0 }
        }
        .padding(.top, topBarLayout.contentPadding)
        .animation(.snappy(duration: 0.2), value: frame.showsSidebar)
        .animation(.snappy(duration: 0.2), value: frame.isAvailable)
        // Whole window sits on glass; the web page paints transparent so this shows through.
        .background {
            WindowGlass.content
                .ignoresSafeArea()
        }
        .background {
            Color.clear
                .ignoresSafeArea()
                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { inset in
                    if topSafeArea != inset { topSafeArea = inset }
                    if !didMeasureSafeArea { didMeasureSafeArea = true }
                }
        }
        .background {
            FullScreenChromeProbe { inset in
                if fullscreenChrome != inset { fullscreenChrome = inset }
            }
        }
        .overlay {
            GeometryReader { geometry in
                if let project = frame.currentProject {
                    // The project mark + name live here rather than in the
                    // toolbar: toolbar items are placed by AppKit relative to
                    // the traffic lights and the toggle, not to our sidebar,
                    // so a fixed offset there drifted into the sidebar. Here
                    // they start from the detail column's real left edge.
                    if frame.isClassicProjectView && !frame.isCanvasExpanded {
                        projectHeader(project)
                            .frame(height: FrameMetrics.toolbarHeight)
                            .offset(x: markStart(windowWidth: geometry.size.width))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .allowsHitTesting(false)
                    }
                    if frame.isClassicProjectView, let panel = frame.projectPanel {
                        // The one divider between chat and panel, full height
                        // (through the header), centred on the slot the
                        // project screen leaves for it.
                        Rectangle()
                            .fill(.primary.opacity(FrameMetrics.columnDividerOpacity))
                            .frame(width: split.dividerWidth)
                            .position(x: geometry.size.width - split.panelWidth - split.dividerWidth / 2,
                                      y: geometry.size.height / 2)
                            .allowsHitTesting(false)
                        Text(panel == .todo ? "Constellations" : panel == .star ? "Star" : panel == .canvas ? "Canvas" : "Artifacts")
                            .font(.headline)
                            .lineLimit(1)
                            .frame(width: max(0, split.panelWidth - 2 * FrameMetrics.contentEdge), alignment: .leading)
                            .position(x: geometry.size.width - split.panelWidth / 2, y: FrameMetrics.toolbarHeight / 2)
                            .allowsHitTesting(false)
                    }
                }
            }
            .ignoresSafeArea()
            .animation(.snappy(duration: 0.2), value: detailWidth)
        }
        .overlay(alignment: .top) {
            if frame.showsWorkspace, let project = frame.currentProject {
                // The strip is not in the layout flow. Pin it to the top of the
                // window, or just under the menu bar when that bar is showing.
                // `contentPadding` keeps the panes below it.
                WorkspaceProjectHeader(frame: frame, project: project, isFullScreen: isFullScreen)
                    .padding(.top, topBarLayout.barTop)
                    .ignoresSafeArea(edges: .top)
            }
        }
        .onGeometryChange(for: Double.self) { $0.size.width } action: { windowWidth = $0 }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
            guard isMainWindow(note) else { return }
            isFullScreen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { note in
            guard isMainWindow(note) else { return }
            isFullScreen = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
            guard isMainWindow(note) else { return }
            isFullScreen = false
        }
        .onAppear { isFullScreen = NSApp.keyWindow?.styleMask.contains(.fullScreen) == true }
        .navigationTitle(title)
        // Fullscreen still paints an opaque titlebar unless both the style and
        // the visibility are cleared — otherwise a solid black strip sits above
        // the glass sidebar/content.
        .toolbarBackground(.hidden, for: .windowToolbar)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        // In full screen the workspace's toolbar is empty, yet macOS kept it as a strip
        // above the tab bar (a "double header"). Hide it with the menu bar; it slides in
        // when the pointer reaches the top, and the probe moves the tab bar under it.
        .windowToolbarFullScreenVisibility(frame.showsWorkspace ? .onHover : .automatic)
        .toolbar(removing: frame.isAvailable ? .title : nil)
        .toolbar {
            if frame.isAvailable && !frame.showsWorkspace {
                ToolbarItem(placement: .navigation) {
                    SquareIconButton(
                        frame.isSidebarOpen ? "Hide Sidebar" : "Show Sidebar",
                        icon: .sidebar,
                        isQuiet: true
                    ) {
                        frame.toggleSidebar()
                    }
                    .help(frame.isSidebarOpen
                          ? String(localized: "Hide sidebar (⌃⌘S)")
                          : String(localized: "Show sidebar (⌃⌘S)"))
                    // Gap after the traffic lights. Hidden shared background
                    // so padding isn't swallowed inside the system capsule.
                    .padding(.leading, FrameMetrics.toolbarToggleLeading)
                }
                .sharedBackgroundVisibility(.hidden)
                if frame.currentProject != nil, frame.isClassicProjectView {
                    ToolbarSpacer(.flexible, placement: .primaryAction)
                    // The icons end `panelIconGap` before the panel divider:
                    // after them comes a spacer as wide as the panel, with the
                    // panel's close button at its far right. One item, laid out
                    // by us, so its width is exactly what `headerLayout` budgets.
                    ToolbarItem(placement: .primaryAction) {
                        if frame.isCanvasExpanded {
                            HStack(spacing: FrameMetrics.toolbarIconSpacing) {
                                canvasExpandAction
                                HeaderIconButton(title: "Close panel", isActive: false) {
                                    frame.togglePanel(.canvas)
                                } label: {
                                    Image(systemName: "xmark")
                                }
                            }
                        } else {
                        HStack(spacing: 0) {
                            HStack(spacing: FrameMetrics.toolbarIconSpacing) {
                                projectAction("Constellations", icon: "checklist", panel: .todo)
                                projectAction("Canvas", icon: "rectangle.on.rectangle.angled", panel: .canvas)
                                projectAction("Artifacts", icon: "tray.full", panel: .artifacts)
                            }
                            if let panel = frame.projectPanel {
                                HStack(spacing: 0) {
                                    Spacer(minLength: 0)
                                    if panel == .canvas { canvasExpandAction }
                                    HeaderIconButton(title: "Close panel", isActive: false) {
                                        frame.togglePanel(panel)
                                    } label: {
                                        Image(systemName: "xmark")
                                    }
                                }
                                .frame(width: headerLayout.spacerWidth(panelWidth: split.panelWidth))
                            }
                        }
                        }
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
            }
        }
        // Orion's dialogs are drawn in the window (not system sheets/alerts)
        // so they share one shape and Orion's own button colours.
        .overlay {
            if frame.isShowingDialog {
                ZStack {
                    Color.black.opacity(0.25)
                        .ignoresSafeArea()
                        .contentShape(.rect)
                        .onTapGesture {}
                        .accessibilityHidden(true)
                    dialog
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                }
                .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.18), value: frame.isShowingDialog)
        .alert("Orion couldn't do that", isPresented: $frame.isShowingError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(frame.errorMessage ?? "")
        }
    }

    /// The chat / panel split of the detail column: the very same value the
    /// project screen lays itself out with.
    private var split: DetailSplit { frame.detailSplit(detailWidth: detailWidth) }

    /// Keeps the workspace panes below the tab strip. Empty until the safe
    /// area has been measured, and empty outside the workspace, so Overview
    /// and Classic don't shift when the window enters or leaves full screen.
    private var topBarLayout: WorkspaceTopBarLayout {
        guard frame.showsWorkspace, didMeasureSafeArea else {
            return WorkspaceTopBarLayout(barTop: 0, contentPadding: 0)
        }
        return WorkspaceTopBarLayout.make(
            safeAreaTop: topSafeArea,
            barHeight: WorkspaceProjectHeader.height,
            isFullScreen: isFullScreen,
            fullscreenChrome: fullscreenChrome
        )
    }

    private func isMainWindow(_ notification: Notification) -> Bool {
        (notification.object as? NSWindow)?.frameAutosaveName == "OrionMain"
    }

    /// Where the project mark starts: the detail column's left edge plus the
    /// usual inset, but never under the traffic lights or the sidebar toggle.
    private func markStart(windowWidth: Double) -> Double {
        let detailStart = max(0, windowWidth - detailWidth)
        let hiddenSidebarStart = isFullScreen
            ? FrameMetrics.projectNameStartFullScreen
            : FrameMetrics.projectNameStartWithoutSidebar
        return max(detailStart + FrameMetrics.contentEdge, hiddenSidebarStart)
    }

    /// The header's width budget: the panel spacer gives way first, and the
    /// project name always keeps at least `ProjectHeaderLayout.minimumNameWidth`.
    private var headerLayout: ProjectHeaderLayout {
        ProjectHeaderLayout(
            windowWidth: windowWidth,
            nameStart: markStart(windowWidth: windowWidth) + FrameMetrics.projectMarkWidth,
            iconsWidth: FrameMetrics.toolbarIconsWidth,
            nameSlack: FrameMetrics.toolbarNameSlack,
            panelIconGap: FrameMetrics.panelIconGap,
            trailingInset: FrameMetrics.toolbarTrailingInset
        )
    }

    private var projectNameMaxWidth: CGFloat? {
        let open = frame.projectPanel == nil ? nil : split.panelWidth
        return headerLayout.nameMaxWidth(panelWidth: open).map { CGFloat($0) }
    }

    /// Project mark + name, truncating with "…" at `projectNameMaxWidth`.
    private func projectHeader(_ project: FrameProject) -> some View {
        HStack(spacing: FrameMetrics.iconTextSpacing) {
            ProjectMark(project: project, revision: frame.logoRevision)
            Text(project.displayName).font(.headline).lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: projectNameMaxWidth, alignment: .leading)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func projectAction(_ title: String, icon: String, panel: ProjectPanel) -> some View {
        // A Star is shown inside Constellations, so that icon stays lit.
        let isActive = frame.projectPanel == panel || (panel == .todo && frame.projectPanel == .star)
        return HeaderIconButton(title: title, isActive: isActive) {
            frame.togglePanel(panel)
        } label: {
            HStack(spacing: 2) {
                Image(systemName: icon)
                if panel == .todo {
                    let count = frame.visibleStream?.stars.filter { $0.status == .needs_you || $0.status == .stuck }.count ?? 0
                    if count > 0 { Text("\(count)").font(.system(size: FrameMetrics.toolbarIconGlyph - 2, weight: .medium)) }
                }
            }
        }
    }

    private var canvasExpandAction: some View {
        HeaderIconButton(title: frame.isCanvasExpanded ? "Restore Canvas width" : "Expand Canvas", isActive: false) {
            frame.isCanvasExpanded.toggle()
        } label: {
            Image(systemName: frame.isCanvasExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
        }
    }

    @ViewBuilder
    private var dialog: some View {
        if let action = frame.documentAction {
            DocumentDialog(action: action) { frame.documentAction = nil }
        } else if let project = frame.deletingProject {
            DeleteProjectDialog(frame: frame, project: project)
        } else if let project = frame.editingProject {
            EditProjectDialog(frame: frame, project: project)
        } else if frame.isCreatingProject {
            NewProjectSheet(frame: frame)
        }
    }

    /// Sidebar column: list only. The toggle is in the window toolbar above.
    private var sidebar: some View {
        FrameSidebar(frame: frame)
            .padding(.top, FrameMetrics.rowPadding)
            .background {
                WindowGlass.sidebar
                    .ignoresSafeArea()
            }
    }

    /// Detail column: native screens draw their own header.
    private var detail: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                if frame.isClassicProjectView {
                    Rectangle()
                        .fill(.primary.opacity(FrameMetrics.columnDividerOpacity))
                        .frame(height: FrameMetrics.columnDividerWidth)
                        .allowsHitTesting(false)
                }
            }
    }

    private var title: String {
        if let project = frame.currentProject { return project.displayName }
        return switch frame.destination {
        case .home: String(localized: "Overview")
        case .inspiration: String(localized: "Inspiration")
        case .taste: String(localized: "Taste")
        case .designSystem: String(localized: "Design System")
        case .settings: String(localized: "Settings")
        default: String(localized: "Orion")
        }
    }
}

/// A small header icon button: `toolbarIconSize` square (wider if it carries
/// a count), the glyph at `toolbarIconGlyph`, a soft fill on hover, and the
/// filled symbol when its panel is open.
private struct HeaderIconButton<Label: View>: View {
    let title: String
    let isActive: Bool
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            label
                .font(.system(size: FrameMetrics.toolbarIconGlyph))
                .symbolVariant(isActive ? .fill : .none)
                .padding(.horizontal, 4)
                .frame(minWidth: FrameMetrics.toolbarIconSize, minHeight: FrameMetrics.toolbarIconSize)
                .background(isHovered ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear),
                            in: .rect(cornerRadius: FrameMetrics.cornerRadius - 1))
                .contentShape(.rect(cornerRadius: FrameMetrics.cornerRadius - 1))
        }
        .buttonStyle(.plain)
        .foregroundStyle(isActive ? .primary : .secondary)
        .help(title)
        .accessibilityLabel(Text(title))
        .onHover { isHovered = $0 }
    }
}

private func isFullScreenToolbarWindow(_ window: NSWindow) -> Bool {
    String(describing: type(of: window)) == "NSToolbarFullScreenWindow"
}

/// How far the menu bar and the full-screen traffic-light window cover `window`,
/// measured from the top of that window. Zero when that chrome is hidden.
private struct FullScreenChromeProbe: NSViewRepresentable {
    var onChange: (CGFloat) -> Void

    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ nsView: Probe, context: Context) {
        nsView.onChange = onChange
        nsView.report()
    }

    final class Probe: NSView {
        var onChange: ((CGFloat) -> Void)?
        private var moveObserver: NSObjectProtocol?
        private var last: CGFloat = -1

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let moveObserver { NotificationCenter.default.removeObserver(moveObserver) }
            moveObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didMoveNotification, object: nil, queue: .main
            ) { [weak self] note in
                guard let moved = note.object as? NSWindow,
                      isFullScreenToolbarWindow(moved) else { return }
                MainActor.assumeIsolated { self?.report() }
            }
            report()
        }

        override func layout() {
            super.layout()
            report()
        }

        isolated deinit {
            if let moveObserver { NotificationCenter.default.removeObserver(moveObserver) }
        }

        func report() {
            let covered = Self.chrome(in: window)
            guard covered != last else { return }
            last = covered
            onChange?(covered)
        }

        /// Distance from the top of `window` down to the bottom of the menu bar
        /// or the full-screen traffic-light window, whichever reaches lower.
        static func chrome(in window: NSWindow?) -> CGFloat {
            guard let window, let screen = window.screen else { return 0 }
            let windowTop = window.frame.maxY
            var covered = windowTop - screen.visibleFrame.maxY
            if covered < 0 { covered = 0 }
            for other in NSApp.windows where other !== window && isFullScreenToolbarWindow(other) {
                let frame = other.frame
                let topGap = windowTop - frame.maxY
                let overlap = windowTop - frame.minY
                guard topGap < 80, topGap > -2, overlap > covered else { continue }
                covered = overlap
            }
            return max(0, covered)
        }
    }
}
