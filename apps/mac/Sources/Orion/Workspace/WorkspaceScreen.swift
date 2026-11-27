import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// A project's workspace: up to three tool panes over a dotted surface, the
/// pixel toolbox, and Waly. Replaces the chat screen (Classic view keeps it).
struct WorkspaceScreen: View {
    @Bindable var frame: FrameModel
    let webView: WKWebView
    @FocusState private var rootFocused: Bool
    @State private var waly = WalyController()
    @State private var surfaceSize: CGSize = .zero
    @State private var isToolStripExpanded = true
    @State private var isDropTargeted = false
    @State private var toolDrag: WorkspaceToolDrag?
    @State private var paneBounds: CGRect = .zero
    @State private var paletteBounds: CGRect = .zero
    @State private var canvasFrame = WalyFrameBox()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let project = frame.currentProject {
            content(frame.workspace(for: project.id), project: project)
        }
    }

    private func content(_ model: WorkspaceModel, project: FrameProject) -> some View {
        let projectID = project.id
        return ZStack(alignment: .bottom) {
            // Keeps the app's one web view mounted: its frame bridge feeds the sidebar.
            if !model.panes.tools.contains(.canvas) {
                WebViewHost(webView: webView)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.identity)
            }
            DottedBackground()
                .contentShape(.rect)
                .onTapGesture { model.clearFocus(); rootFocused = true }
            paneArea(model, projectID: projectID)
                .padding(OrionSpacing.md)
            WorkspaceToolPalette(
                isExpanded: $isToolStripExpanded,
                open: model.panes.tools,
                choose: { openTool($0, in: model) },
                moveDrag: { toolDrag = $0 },
                endDrag: { tool, location in
                    toolDrag = nil
                    if canDropTool(at: location) { openTool(tool, in: model) }
                }
            )
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(WorkspaceToolDrag.coordinateSpace))
            } action: { paletteBounds = $0 }
            .padding(.bottom, WorkspaceToolPalette.bottomInset)
            if isDropTargeted || toolDrag.map({ canDropTool(at: $0.location) }) == true {
                dropHighlight
            }
            if let toolDrag {
                WorkspaceToolGlyph(tool: toolDrag.tool)
                    .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
                    .frame(width: OrionSpacing.xl, height: OrionSpacing.xl)
                    .background(WorkspaceChrome.surface(in: scheme, tint: 0.22), in: .rect(cornerRadius: OrionRadius.small))
                    .position(toolDrag.location)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            CircleOverlay(controller: waly)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .topLeading) { WalyLayer(controller: waly, bounds: surfaceSize) }
        .coordinateSpace(name: WorkspaceToolDrag.coordinateSpace)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { surfaceSize = $0 }
        .background {
            WalyInputObserver(
                tap: { if !frame.isShowingDialog { waly.tap() } },
                pointer: { waly.pointer = $0 },
                // esc reaches Waly even when a pane (web view, Docs text, address field) has focus.
                escape: {
                    // A pill fading while Waly rests isn't worth taking esc from the focused pane.
                    guard !frame.isShowingDialog, waly.state.isVisible || waly.reply?.style == .bubble else { return false }
                    waly.cancel()
                    return true
                }
            )
            .allowsHitTesting(false)
        }
        .font(OrionFont.ui(size: 13))
        .focusable()
        .focused($rootFocused)
        .focusEffectDisabled()
        .onDrop(of: Self.inputTypes, isTargeted: $isDropTargeted) { providers in
            accept(providers, into: model)
        }
        .onPasteCommand(of: Self.inputTypes) { providers in
            guard rootFocused, model.focused == nil else { return }
            _ = accept(providers, into: model)
        }
        .onChange(of: projectID, initial: true) { _, _ in
            isToolStripExpanded = true
            toolDrag = nil
            waly.cancel()
            model.clearFocus()
            rootFocused = true
        }
        .onAppear {
            waly.speaker = { WalyVoice.speak($0) }
            waly.stopSpeaking = { WalyVoice.stop() }
            // Captures only the frame and a weak controller (never `self`, whose @State
            // holds the controller), so the controller can't retain itself. The project's
            // model is looked up when it's needed: this view stays the same across projects.
            let controller = waly
            let frame = frame
            controller.takePendingQuestion = {
                frame.currentProject.map { frame.workspace(for: $0.id) }?.takeWalyQuestion()
            }
            controller.onSend = { [weak controller] transcript, strokes in
                guard let controller, let project = frame.currentProject else { return }
                let session = controller.session
                let model = frame.workspace(for: project.id)
                let captured = await WalyCapture.circles(for: strokes, model: model)
                var ids: [String] = []
                for item in captured {
                    guard controller.isCurrent(session) else { return }
                    guard let png = item.png else { continue }
                    let url = FileManager.default.temporaryDirectory.appending(path: "waly-circle-\(UUID().uuidString).png")
                    guard (try? png.write(to: url)) != nil else { continue }
                    if let id = await frame.stageStreamAttachment(url) {
                        ids.append(id)
                    } else {
                        frame.errorMessage = nil // The picture is just left out; no alert.
                    }
                    try? FileManager.default.removeItem(at: url)
                }
                await Self.sendToWaly(transcript, frame: frame, waly: controller, session: session, model: model,
                                      circles: captured.map(\.circle), extraAttachmentIDs: ids)
            }
        }
        // Orion went to the background: the microphone turns off.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            // Not while summoned: the first summon's microphone / Speech Recognition
            // prompts come from another process and make Orion resign active.
            if waly.state == .listening || waly.state == .pointing { waly.cancel() }
        }
        .onChange(of: frame.visibleStream) { old, new in
            let awaiting = waly.isAwaitingReply // before observe: the reply that adds screens may end tracking
            waly.observe(new)
            // A reply that adds canvas screens opens the Canvas (build previews show there too).
            if let old, let new, new.screens.count > old.screens.count, awaiting {
                model.request(.canvas)
            }
        }
        // Leaving for Classic, Home or Inspiration: turn the microphone and the wand off.
        .onDisappear {
            waly.cancel()
            waly.onSend = nil
            waly.takePendingQuestion = nil
        }
        .onExitCommand { waly.cancel(); model.clearFocus(); rootFocused = true }
        .onChange(of: frame.workspaceCanvasRoomID, initial: true) { _, _ in
            frame.setWorkspaceCanvas(model.panes.tools.contains(.canvas))
        }
        .onChange(of: model.panes.tools.contains(.canvas)) { _, visible in
            frame.setWorkspaceCanvas(visible)
        }
        .onKeyPress(phases: .down) { press in
            if press.key == .escape {
                waly.cancel()
                model.clearFocus()
                rootFocused = true
                return .handled
            }
            guard let character = press.characters.first,
                  let tool = WorkspacePanes.shortcut(key: character,
                                                     commandOrControl: press.modifiers.contains(.command) || press.modifiers.contains(.control),
                                                     focusedPane: model.focused)
            else { return .ignored }
            model.request(tool)
            return .handled
        }
    }

    /// Opens a named tool and/or sends the request to Orion, then has Waly follow the answer.
    /// Static so closures stored on the controller (`onSend`) can call it without capturing the view.
    /// `session` is the controller's session when the send began; esc or a new summon since then
    /// makes this do nothing.
    @MainActor
    static func sendToWaly(_ transcript: String, frame: FrameModel, waly: WalyController, session: Int,
                           model: WorkspaceModel, circles: [WalyCircle], extraAttachmentIDs: [String]) async {
        // Cancelled while the circled pictures were taken or staged: open nothing, send nothing.
        guard waly.isCurrent(session), waly.state == .thinking else { return }
        let (tool, rest) = WalyIntent.parse(transcript)
        if let tool {
            model.request(tool)
            let opened = model.panes.tools.contains(tool)
            if !opened, model.panes.tools.count >= PaneLayout.maxPanes {
                waly.say(.pill("Close a pane first"))
            }
            if rest.isEmpty, circles.isEmpty {
                if opened { waly.say(.pill("Opened \(tool.title)")) }
                waly.apply(.done)
                return
            }
        }
        let body = WalyRequest.body(transcript: tool == nil ? transcript : rest, openTools: model.panes.tools,
                                    focused: model.focused, docsName: model.droppedFile?.lastPathComponent,
                                    circles: circles)
        let known = Set(frame.visibleStream?.messages.map(\.id) ?? [])
        let (provider, chosen) = frame.selectedStreamModel
        let attachments = model.pendingAttachmentIDs + extraAttachmentIDs
        guard waly.isCurrent(session), waly.state == .thinking else { return }
        let sent = await frame.sendStream(body, provider: provider, model: chosen, attachmentIDs: attachments)
        if sent { model.pendingAttachmentIDs.removeAll() }
        // Cancelled (esc, or the workspace went away) while sending: stay quiet.
        guard waly.isCurrent(session), waly.state == .thinking else { return }
        guard sent else {
            frame.errorMessage = nil // Waly says it; no second alert.
            waly.say(.pill("I couldn't send that. Tap ⌥ to try again"))
            waly.apply(.stuck)
            return
        }
        waly.track(knownMessageIDs: known)
        waly.observe(frame.visibleStream)
    }

    private func canDropTool(at location: CGPoint) -> Bool {
        paneBounds.contains(location) && !paletteBounds.contains(location)
    }

    private func openTool(_ tool: WorkspaceTool, in model: WorkspaceModel) {
        model.clearFocus()
        rootFocused = true
        model.request(tool)
    }

    private func paneArea(_ model: WorkspaceModel, projectID: String) -> some View {
        GeometryReader { geometry in
            let rects = PaneLayout.frames(count: model.panes.tools.count, in: geometry.size, gap: OrionSpacing.xs)
            ZStack(alignment: .topLeading) {
                if model.panes.tools.isEmpty {
                    EmptyStateKeyboard(
                        summon: { waly.tap() },
                        openTool: { openTool($0, in: model) }
                    )
                        .frame(width: geometry.size.width, height: geometry.size.height)
                }
                ForEach(Array(model.panes.tools.enumerated()), id: \.element) { index, tool in
                    let rect = rects[index]
                    PaneChrome(tool: tool, isFocused: model.focused == tool, isFlashing: model.flashing == tool,
                               close: {
                                   let wasFocused = model.focused == tool
                                   model.close(tool)
                                   if wasFocused { rootFocused = true }
                               }) {
                        paneContent(tool, model: model, projectID: projectID)
                            .id(projectID)
                    }
                    .frame(width: rect.width, height: rect.height)
                    // Measured inside the offset so the rect includes it.
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(WorkspaceToolDrag.coordinateSpace)) } action: {
                        model.paneRects[tool] = $0
                    }
                    .background {
                        PanePointerObserver {
                            if !frame.isShowingDialog, model.panes.tools.contains(tool) {
                                model.focused = tool
                            }
                        }
                        .allowsHitTesting(false)
                    }
                    .offset(x: rect.minX, y: rect.minY)
                    .transition(tool == .canvas ? .identity : .opacity.combined(with: .scale(scale: 0.97)))
                }
            }
            .animation(.snappy(duration: OrionMotion.standard), value: model.panes.tools)
        }
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(WorkspaceToolDrag.coordinateSpace))
        } action: { paneBounds = $0 }
    }

    private static let inputTypes: [UTType] = [.fileURL, .url, .plainText]

    private var dropHighlight: some View {
        let outline = RoundedRectangle(cornerRadius: OrionRadius.large)
        let highlight = OrionColorRole.focus.resolve(in: scheme)
        return outline
            .fill(highlight.opacity(0.06))
            .overlay(outline.strokeBorder(highlight, style: StrokeStyle(lineWidth: 3, dash: [10, 8])))
            .overlay {
                Text("Let go to open")
                    .font(OrionFont.ui(size: 14, weight: .bold))
                    .foregroundStyle(highlight)
                    .padding(OrionSpacing.sm)
                    .background(OrionColorRole.canvas.resolve(in: scheme), in: RoundedRectangle(cornerRadius: OrionRadius.small))
            }
            .padding(OrionSpacing.md)
            .allowsHitTesting(false)
    }

    private func accept(_ providers: [NSItemProvider], into model: WorkspaceModel) -> Bool {
        guard let projectID = frame.currentProject?.id else { return false }
        for provider in providers {
            guard let type = Self.inputTypes.first(where: {
                provider.hasItemConformingToTypeIdentifier($0.identifier)
            }) else { continue }

            // Begin loading while the drop still has access to the provider.
            provider.loadItem(forTypeIdentifier: type.identifier) { @Sendable value, _ in
                let item: DroppedItem?
                if type == .plainText, let text = (value as? String) ?? (value as? Data).flatMap({ String(data: $0, encoding: .utf8) }) {
                    item = DropClassifier.classify(text: text)
                } else if let url = (value as? URL) ?? (value as? Data).flatMap({ URL(dataRepresentation: $0, relativeTo: nil) }) {
                    item = url.isFileURL ? DropClassifier.classify(fileURL: url) : DropClassifier.classify(text: url.absoluteString)
                } else {
                    item = nil
                }
                guard let item else { return }
                Task { @MainActor in
                    model.receive(item)
                    if case .file(let url) = item,
                       frame.currentProject?.id == projectID,
                       let id = await frame.stageStreamAttachment(url) {
                        model.pendingAttachmentIDs.append(id)
                    } else if case .file = item {
                        // The file is already open in Docs. A failed chat upload
                        // should not cover that preview with an error.
                        frame.errorMessage = nil
                    }
                }
            }
            return true
        }
        return false
    }

    @ViewBuilder
    func paneContent(_ tool: WorkspaceTool, model: WorkspaceModel, projectID: String) -> some View {
        switch tool {
        case .docs:
            DocsPane(projectID: projectID,
                     droppedFile: Binding(get: { model.droppedFile }, set: { model.droppedFile = $0 }),
                     droppedText: Binding(get: { model.droppedText }, set: { model.droppedText = $0 }))
        case .browser:
            BrowserPane(url: Binding(get: { model.browserURL }, set: { model.browserURL = $0 }),
                        register: { [weak model] in model?.captures[.browser] = $0 })
        case .canvas:
            // CanvasBoard lays the web view out to fill the pane, so its frame is the web view's.
            CanvasBoard(frame: frame, webView: webView)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(WorkspaceToolDrag.coordinateSpace)) } action: {
                    canvasFrame.rect = $0
                }
                .onAppear {
                    // Captures only the web view and the frame box, never `self`.
                    let webView = webView
                    let box = canvasFrame
                    model.captures[.canvas] = WalyPaneCapture { rect in
                        let local = rect.offsetBy(dx: -box.rect.minX, dy: -box.rect.minY)
                        return (await WalyCapture.snapshot(webView, local: local), nil)
                    }
                }
        case .terminal:
            TerminalPane(directory: FileManager.default.homeDirectoryForCurrentUser)
        }
    }
}

/// Native pane contents handle mouse events directly. Observe the click without
/// consuming it so SwiftUI and AppKit panes use the same focus outline.
private struct PanePointerObserver: NSViewRepresentable {
    let onClick: () -> Void

    func makeNSView(context: Context) -> ObserverView { ObserverView() }

    func updateNSView(_ view: ObserverView, context: Context) { view.onClick = onClick }

    final class ObserverView: NSView {
        var onClick: (() -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                if let self, event.window === window, !isHiddenOrHasHiddenAncestor,
                   bounds.contains(convert(event.locationInWindow, from: nil)) {
                    onClick?()
                }
                return event
            }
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
