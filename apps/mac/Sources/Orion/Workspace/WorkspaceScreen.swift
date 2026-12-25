import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// A project's workspace: up to three tool panes over a plain surface, the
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
    @AppStorage(NativeCanvas.defaultsKey) private var usesNativeCanvas = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let project = frame.currentProject {
            content(frame.workspace(for: project.id), project: project)
        }
    }

    private func content(_ model: WorkspaceModel, project: FrameProject) -> some View {
        let projectID = project.id
        // Questions are answered in the capsule chat, so they do not bring a second Bloom.
        let showsWalyActions = Self.showsActionLayer(
            stagedLink: model.stagedLink != nil, developmentSetup: model.developmentSetup != nil,
            websiteBuild: model.websiteBuild != nil, docUndo: model.walyDocUndo != nil)
        return ZStack(alignment: .bottom) {
            // Keeps the app's one web view mounted: its frame bridge feeds the sidebar
            // (and reads and saves the native board).
            if !model.panes.tools.contains(.canvas) || usesNativeCanvas {
                WebViewHost(webView: webView)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.identity)
            }
            WorkspaceSurface()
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
        .overlay(alignment: .topLeading) {
            WalyOverlay(model: model, frame: frame, waly: waly, bounds: surfaceSize,
                        canvas: canvasFrame, showsActions: showsWalyActions)
                .id(projectID)
        }
        .coordinateSpace(name: WorkspaceToolDrag.coordinateSpace)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { surfaceSize = $0 }
        .background {
            if !frame.isShowingDialog {
                WalyPanelAnchor(controller: waly)
                    .allowsHitTesting(false)
            }
            WalyInputObserver(
                controller: waly,
                tap: { if !frame.isShowingDialog { waly.tap() } },
                // esc reaches Waly even when a pane (web view, Docs text, address field) has focus.
                escape: { !frame.isShowingDialog && Self.escape(model: model, waly: waly) }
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
        .onChange(of: projectID, initial: true) { old, new in
            isToolStripExpanded = true
            toolDrag = nil
            Self.changeProject(from: old, to: new, frame: frame, waly: waly)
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
            controller.onRunSiteOnCanvas = { [weak controller] session in
                guard let controller, let project = frame.currentProject else { return }
                await WalyDevelopment.open(frame: frame, model: frame.workspace(for: project.id), waly: controller,
                                           session: session, purpose: .canvas, startPreview: frame.buildPreview.start)
            }
            frame.siteFlowMapper.onFailure = { [weak controller] in
                controller?.say(.init(text: "I couldn't map this site's pages", style: .bubble))
            }
            controller.onOpenResult = { focus in
                guard let project = frame.currentProject else { return }
                Self.openWalyResult(focus, frame: frame, model: frame.workspace(for: project.id))
            }
            controller.resolveStroke = { stroke in
                guard let project = frame.currentProject else { return nil }
                let model = frame.workspace(for: project.id)
                guard let captured = await WalyCapture.circles(for: [stroke], model: model).first else { return nil }
                return WalyCapturedCircle(circle: captured.circle, png: captured.png, things: captured.things,
                                          taskID: captured.taskID, live: captured.live, pageID: captured.pageID)
            }
            Self.connectSending(controller, frame: frame)
        }
        .onChange(of: waly.state) { _, state in
            Self.presentPendingQuestion(model: model, waly: waly, state: state)
        }
        .onChange(of: model.walyQuestion?.message) { _, message in
            if message == nil { waly.clearPrompt() }
        }
        .onChange(of: frame.visibleStream) { old, new in
            let awaiting = waly.isAwaitingReply // before observe: the reply that adds screens may end tracking
            waly.observe(new)
            if let preview = model.activeDevelopmentPreview(roomID: new?.roomID),
               let before = old?.stars.first(where: { $0.id == preview.starID }), before.status != .done,
               new?.stars.first(where: { $0.id == preview.starID })?.status == .done {
                model.browserReload += 1
            }
            // A reply that adds canvas screens opens the Canvas (build previews show there too).
            if let old, let new, new.screens.count > old.screens.count, awaiting {
                model.request(.canvas)
            }
        }
        // Leaving for Classic, Home or Inspiration: turn the microphone and the cursor off.
        .onDisappear {
            waly.cancelAll()
            waly.onSend = nil
            waly.onRunSiteOnCanvas = nil
            waly.takePendingQuestion = nil
        }
        .onExitCommand { waly.cancel(); model.clearFocus(); rootFocused = true }
        .onChange(of: frame.workspaceCanvasRoomID, initial: true) { _, _ in
            frame.setWorkspaceCanvas(model.panes.tools.contains(.canvas))
        }
        .onChange(of: model.panes.tools.contains(.canvas)) { _, visible in
            frame.setWorkspaceCanvas(visible)
        }
        // The page's tab depends on the switch: only the web Canvas needs "user-flows".
        .onChange(of: usesNativeCanvas) {
            frame.setWorkspaceCanvas(model.panes.tools.contains(.canvas))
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

    /// esc, when it is Waly's to take. Dismissing a question brings in one that was waiting for it.
    @MainActor
    static func escape(model: WorkspaceModel, waly: WalyController) -> Bool {
        if waly.collapse() { return true }
        let actions = showsActionLayer(
            stagedLink: model.stagedLink != nil, developmentSetup: model.developmentSetup != nil,
            websiteBuild: model.websiteBuild != nil, docUndo: model.walyDocUndo != nil)
        // A pill fading while Waly rests isn't worth taking esc from the focused pane.
        guard actions || waly.state.isVisible || waly.reply?.style == .bubble || waly.prompt != nil else { return false }
        let wasListening = waly.state.isListening
        waly.cancel()
        if !wasListening {
            model.dismissWalyActions()
            presentPendingQuestion(model: model, waly: waly, state: waly.state)
        }
        return true
    }

    /// Stops what Waly was doing for the project being left. Nothing asked there can be answered
    /// anywhere else, so its questions go too.
    @MainActor
    static func changeProject(from old: String, to new: String, frame: FrameModel, waly: WalyController) {
        if old != new { frame.workspace(for: old).dropWalyQuestions() }
        waly.cancelAll()
    }

    /// What Waly does with words that were typed or said. Static so tests drive the same path as the view.
    @MainActor
    static func connectSending(_ controller: WalyController, frame: FrameModel) {
        controller.onSend = { [weak controller] transcript, strokes in
            guard let controller, let project = frame.currentProject else { return }
            let session = controller.session
            let model = frame.workspace(for: project.id)
            // The question showing when the words were sent, if any.
            let asked = controller.prompt
            model.walyQuestion = nil
            controller.clearPrompt()
            model.walyDocUndo = nil
            guard let asked, let question = asked.question else {
                await Self.receive(transcript, strokes: strokes, frame: frame, controller: controller,
                                   session: session, model: model, project: project)
                return
            }
            let picked = WalyAgentLoop.offeredAnswer(transcript, in: asked.answers.map(\.title))
            // An ordinary question has no request behind it: the named button is pressed, and
            // anything else is a request of its own.
            guard let resume = question.resume else {
                if let picked {
                    asked.answers[picked].choose()
                } else {
                    await Self.receive(transcript, strokes: strokes, frame: frame, controller: controller,
                                       session: session, model: model, project: project, isReply: true,
                                       putBack: { Self.offer(question, model: model, waly: controller, session: session) })
                }
                return
            }
            let gathered = await Self.gather(WalyIntent.parse(transcript).rest, strokes: strokes,
                                             controller: controller, session: session, model: model)
            guard !controller.isStopped(session) else { return }
            WalyDevelopment.adoptRunningSite(frame: frame, model: model)
            await resume(WalyTypedReply(
                text: transcript, picked: picked, circles: gathered.captured.map(\.circle),
                marks: gathered.captured.compactMap(\.mark), session: session,
                asNewRequest: { [weak controller] putBack in
                    guard let controller else { return }
                    await Self.receive(transcript, strokes: strokes, frame: frame, controller: controller,
                                       session: session, model: model, project: project, gathered: gathered,
                                       isReply: true, putBack: putBack)
                }))
        }
    }

    /// What was circled or pointed at as the words were sent.
    struct WalyGathered {
        let captured: [WalyCapturedCircle]
        let pointed: (circle: WalyCircle, png: Data?)?
    }

    @MainActor
    private static func gather(_ spoken: String, strokes: [[CGPoint]], controller: WalyController,
                               session: Int, model: WorkspaceModel) async -> WalyGathered {
        let sentFrom = controller.anchor
        if controller.ownsFigure(session), let stroke = strokes.first {
            let rect = WalyCapture.bounds(of: stroke)
            if !rect.isNull { controller.anchor = CGPoint(x: rect.maxX, y: rect.minY) }
        }
        await controller.waitForCircles()
        // Circles were resolved when they were drawn. Capture again only if that never ran.
        let captured: [WalyCapturedCircle]
        if !controller.drawnCircles.isEmpty {
            captured = controller.drawnCircles
        } else {
            captured = await WalyCapture.circles(for: strokes, model: model).map {
                WalyCapturedCircle(circle: $0.circle, png: $0.png, things: $0.things,
                                   taskID: $0.taskID, live: $0.live, pageID: $0.pageID)
            }
        }
        let circles = captured.map(\.circle)
        if controller.ownsFigure(session) {
            if let target = captured.compactMap(\.mark).compactMap(\.target).first {
                controller.target = target
            } else if let circle = circles.first, let id = circle.screenID {
                controller.target = .screen(id: id, circle: circle)
            }
        }
        // No circle (none drawn, or it missed): "make this blue" means what the cursor was on at the second tap.
        let pointed = circles.isEmpty && WalyIntent.refersToSomethingOnScreen(spoken)
            ? await WalyCapture.pointed(at: sentFrom, model: model) : nil
        return WalyGathered(captured: captured, pointed: pointed)
    }

    /// Words that are a request of their own. `isReply` says they were typed or spoken to a question:
    /// they may be a no, so they go to the planner and nowhere after it. `putBack` asks it again.
    @MainActor
    private static func receive(_ transcript: String, strokes: [[CGPoint]], frame: FrameModel,
                                controller: WalyController, session: Int, model: WorkspaceModel,
                                project: FrameProject, gathered given: WalyGathered? = nil,
                                isReply: Bool = false, putBack: (@MainActor () -> Void)? = nil) async {
        let intent = WalyIntent.parse(transcript)
        let spoken = intent.rest
        if model.stagedLink != nil, WalyIntent.viewsStagedLink(spoken) {
            if model.viewStagedLink() { controller.applyOwned(.done, session: session) }
            else {
                model.approvalError = "Close a pane to make room for Browser."
                controller.applyOwned(.needsYou, session: session)
            }
            return
        }
        if WalyIntent.showsSiteOnCanvas(spoken) {
            await WalyDevelopment.showSiteOnCanvas(frame: frame, model: model, waly: controller, session: session)
            return
        }
        if WalyIntent.startsDevelopmentServer(spoken) {
            await WalyDevelopment.open(frame: frame, model: model, waly: controller, session: session,
                                       startPreview: frame.buildPreview.start)
            return
        }
        if WalyIntent.explainsRepository(spoken) {
            await WalyDevelopment.open(frame: frame, model: model, waly: controller, session: session,
                                       purpose: .explain, startPreview: frame.buildPreview.start)
            return
        }
        if spoken.isEmpty, intent.tool != nil, strokes.isEmpty {
            await Self.sendToWaly(transcript, frame: frame, waly: controller, session: session, model: model,
                                  circles: [], extraAttachmentIDs: [])
            return
        }
        let gathered: WalyGathered
        if let given {
            gathered = given
        } else {
            gathered = await gather(spoken, strokes: strokes, controller: controller, session: session, model: model)
        }
        let captured = gathered.captured
        let pointed = gathered.pointed
        let circles = captured.map(\.circle)
        let marks = captured.compactMap(\.mark)
        WalyDebugLog.write("send \"\(spoken)\" strokes=\(strokes.count) circles=\(circles.map { "\($0.tool.rawValue):\($0.detail ?? "no detail")" }) pointer=\(pointed?.circle.detail ?? "none")")
        WalyDevelopment.adoptRunningSite(frame: frame, model: model)
        let roomID = frame.visibleStream?.roomID
        let pictures = captured.map(\.png) + [pointed?.png]
        let send: @MainActor (Int, Bool) async -> Void = { [weak controller, weak model] session, forceChat in
            guard let controller, let model, frame.visibleStream?.roomID == roomID else { return }
            await Self.sendCapturedRequest(transcript, spoken: spoken, frame: frame, controller: controller,
                                           session: session, model: model, circles: circles,
                                           pointedAt: pointed?.circle, pictures: pictures, forceChat: forceChat)
        }
        if let roomID, !spoken.isEmpty, !controller.isStopped(session) {
            let preview = model.activeDevelopmentPreview(roomID: roomID)
            let body = WalyRequest.body(transcript: "", openTools: model.panes.tools, focused: model.focused,
                                        docsName: model.droppedFile?.lastPathComponent ?? model.docs.current?.title, circles: circles,
                                        previewPath: preview.flatMap { _ in model.browserPageURL?.path(percentEncoded: true) },
                                        stagedLink: model.stagedLink, pointedAt: pointed?.circle)
            if WalyAgentFlag.isOn() {
                let handled = await WalyAgent.run(
                    request: transcript, session: session, roomID: roomID, projectID: project.id,
                    frame: frame, model: model, waly: controller, circles: circles,
                    pointedAt: pointed?.circle, marks: marks, askAgain: putBack, isReply: isReply)
                guard !controller.isStopped(session), frame.visibleStream?.roomID == roomID,
                      frame.currentProject?.id == project.id else { return }
                // The planner chose, finished, or asked its own question about
                // this request. If it failed or timed out, the chooser below
                // takes the request instead of a vague catch-all offer.
                if handled || isReply { return }
            }
            let choice = await frame.routeWalyAction(transcript, context: body, roomID: roomID)
            guard !controller.isStopped(session), frame.visibleStream?.roomID == roomID,
                  frame.currentProject?.id == project.id else { return }
            // Safety net for a clear "write a doc" request the chooser read as
            // screens. Editing the open doc stays the chooser's call.
            if choice.buildsScreens, WalyDesign.wantsDocument(spoken) {
                await WalyDocuments.write(spoken, edit: false, roomID: roomID, frame: frame,
                                          model: model, waly: controller, session: session)
                return
            }
            switch choice {
            case .siteToCanvas:
                await WalyDevelopment.showSiteOnCanvas(frame: frame, model: model, waly: controller, session: session)
                return
            case .ask:
                Self.offer(.init(
                    message: "Would you like to open the live site on Canvas?", button: "Show the site on Canvas",
                    accept: { [weak controller, weak model] nextSession in
                        guard let controller, let model, frame.visibleStream?.roomID == roomID else { return }
                        await WalyDevelopment.showSiteOnCanvas(frame: frame, model: model, waly: controller, session: nextSession)
                    },
                    answer: { await send($0, true) }
                ), model: model, waly: controller, session: session)
                return
            case .createScreen(let title, let confirm):
                let design: @MainActor (Int) async -> Void = { [weak controller, weak model] nextSession in
                    guard let controller, let model else { return }
                    await WalyDesign.createScreen(spoken, title: title, roomID: roomID,
                                                  frame: frame, model: model, waly: controller, session: nextSession)
                }
                if confirm {
                    Self.offer(.init(message: "Would you like me to design a screen on Canvas?",
                                     button: "Design a screen", accept: design,
                                     answer: { await send($0, true) }),
                               model: model, waly: controller, session: session)
                } else { await design(session) }
                return
            case .createFlow(let title, let confirm):
                let design: @MainActor (Int) async -> Void = { [weak controller, weak model] nextSession in
                    guard let controller, let model else { return }
                    await WalyDesign.generate(spoken, title: title, screen: nil, roomID: roomID,
                                              frame: frame, model: model, waly: controller, session: nextSession)
                }
                if confirm {
                    Self.offer(.init(message: "Would you like me to design a flow on Canvas?",
                                     button: "Design a flow", accept: design,
                                     answer: { await send($0, true) }),
                               model: model, waly: controller, session: session)
                } else { await design(session) }
                return
            case .variations(_, let count, let confirm):
                let aimed = circles.isEmpty ? (pointed.map { [$0.circle] } ?? []) : circles
                let screens = WalyDesign.selectedScreens(circles: aimed, screens: frame.visibleStream?.screens ?? [])
                guard let source = screens.first else {
                    model.dismissWalyActions()
                    controller.sayOwned(.init(text: "Circle the screen you want options for.", style: .bubble), session: session)
                    if controller.ownsFigure(session) { controller.showFailure() }
                    return
                }
                let design: @MainActor (Int) async -> Void = { [weak controller, weak model] nextSession in
                    guard let controller, let model else { return }
                    await WalyDesign.variations(spoken, count: count, screen: source, roomID: roomID,
                                                frame: frame, model: model, waly: controller, session: nextSession)
                }
                if confirm {
                    Self.offer(.init(message: "Would you like me to make \(count) options next to \(source.name)?",
                                     button: "Make the options", accept: design,
                                     answer: { await send($0, true) }),
                               model: model, waly: controller, session: session)
                } else { await design(session) }
                return
            case .board(let title, let brief, let confirm):
                let layOut: @MainActor (Int) async -> Void = { [weak controller, weak model] nextSession in
                    guard let controller, let model else { return }
                    await WalyDesign.board(spoken, title: title, brief: brief, roomID: roomID,
                                           frame: frame, model: model, waly: controller, session: nextSession)
                }
                if confirm {
                    Self.offer(.init(
                        message: "Would you like me to put this on Canvas?",
                        button: "Put it on Canvas", accept: layOut,
                        answer: { await send($0, true) }
                    ), model: model, waly: controller, session: session)
                } else { await layOut(session) }
                return
            case .editScreen(let confirm):
                let aimed = circles.isEmpty ? (pointed.map { [$0.circle] } ?? []) : circles
                let screens = WalyDesign.selectedScreens(circles: aimed, screens: frame.visibleStream?.screens ?? [])
                guard !screens.isEmpty else {
                    model.dismissWalyActions()
                    controller.sayOwned(.init(text: "Circle one design screen on Canvas and tell me what to change.", style: .bubble), session: session)
                    controller.applyOwned(.needsYou, session: session)
                    return
                }
                let design: @MainActor (Int) async -> Void = { [weak controller, weak model] nextSession in
                    guard let controller, let model else { return }
                    await WalyDesign.editScreens(transcript, screens: screens, circles: aimed, roomID: roomID,
                                                 frame: frame, model: model, waly: controller, session: nextSession)
                }
                if confirm {
                    let several = screens.count > 1
                    Self.offer(.init(
                        message: several ? "Would you like me to update \(screens.count) screens?"
                            : "Would you like me to update \(screens[0].name)?",
                        button: several ? "Update the screens" : "Update the screen",
                        accept: design, answer: { await send($0, true) }),
                               model: model, waly: controller, session: session)
                } else { await design(session) }
                return
            case .editElement(let edit, let confirm):
                let change: @MainActor (Int) async -> Void = { [weak controller, weak model] nextSession in
                    guard let controller, let model else { return }
                    await WalyElementEditor.perform(edit, marks: marks, session: nextSession, frame: frame,
                                                    model: model, waly: controller, describe: { await send($0, false) })
                }
                if confirm {
                    Self.offer(.init(
                        message: "Would you like me to change this?",
                        button: "Change it", accept: change, answer: { await send($0, true) }
                    ), model: model, waly: controller, session: session)
                } else { await change(session) }
                return
            case .document(let edit, let confirm):
                let write: @MainActor (Int) async -> Void = { [weak controller, weak model] nextSession in
                    guard let controller, let model else { return }
                    await WalyDocuments.write(spoken, edit: edit, roomID: roomID, frame: frame,
                                              model: model, waly: controller, session: nextSession)
                }
                if confirm {
                    Self.offer(.init(
                        message: edit ? "Would you like me to revise the open draft?" : "Would you like me to write a new doc?",
                        button: edit ? "Revise the doc" : "Write a doc", accept: write,
                        answer: { await send($0, true) }
                    ), model: model, waly: controller, session: session)
                } else { await write(session) }
                return
            case .draw(let confirm):
                let draw: @MainActor (Int) async -> Void = { [weak controller, weak model] nextSession in
                    guard let controller, let model else { return }
                    await WalyDrawing.draw(spoken, roomID: roomID, frame: frame, model: model,
                                           waly: controller, session: nextSession)
                }
                if confirm {
                    Self.offer(.init(
                        message: "Would you like me to sketch this on Canvas?",
                        button: "Draw on Canvas", accept: draw, answer: { await send($0, true) }
                    ), model: model, waly: controller, session: session)
                } else { await draw(session) }
                return
            case .fallback:
                break
            }
        }
        await send(session, false)
    }

    /// A click on Waly's result opens the screen, doc, or canvas it named.
    @MainActor
    private static func openWalyResult(_ focus: WalyResultFocus, frame: FrameModel, model: WorkspaceModel) {
        guard let roomID = frame.visibleStream?.roomID else { return }
        switch focus {
        case .none:
            break
        case .canvas:
            model.request(.canvas)
        case .docs:
            model.request(.docs)
            model.focused = .docs
        case .screen(let id):
            model.request(.canvas)
            frame.focusWorkspaceScreen(id, roomID: roomID)
        case .doc(let id):
            let needle = id.lowercased()
            if let entry = model.docs.documents.entries.first(where: { $0.id.uuidString.lowercased() == needle }) {
                _ = model.docs.selectNow(entry.id)
            }
            model.request(.docs)
            model.focused = .docs
        case .flow(let id):
            model.request(.canvas)
            let needle = id.lowercased()
            let flow = frame.visibleStream?.flows.first {
                $0.id.lowercased() == needle || $0.name.lowercased() == needle
            }
            if let key = flow?.plan.screens.first?.key,
               let screen = frame.visibleStream?.screens.first(where: { $0.screenKey == key }) {
                frame.focusWorkspaceScreen(screen.id, roomID: roomID)
            }
        }
    }

    @MainActor
    private static func sendCapturedRequest(_ transcript: String, spoken: String, frame: FrameModel,
                                            controller: WalyController, session: Int, model: WorkspaceModel,
                                            circles: [WalyCircle], pointedAt: WalyCircle?, pictures: [Data?],
                                            forceChat: Bool) async {
        let preview = model.activeDevelopmentPreview(roomID: frame.visibleStream?.roomID)
        let isWebsiteEdit = !forceChat && WalyDevelopment.editPrompt(spoken, preview: preview, circles: circles) != nil
        var ids: [String] = []
        for png in pictures where !isWebsiteEdit {
            guard !controller.isStopped(session) else { return }
            guard let png else { continue }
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
                              circles: circles, pointedAt: pointedAt, extraAttachmentIDs: ids, forceChat: forceChat)
    }

    /// Shows a question on the figure, or holds it until the owner isn't speaking.
    @MainActor
    static func offer(_ question: WorkspaceModel.WalyQuestion, model: WorkspaceModel, waly: WalyController, session: Int) {
        guard !waly.isStopped(session) else { return }
        if waly.ownsFigure(session) {
            model.walyQuestion = question
            waly.apply(.needsYou)
            if waly.reply?.text != question.message {
                if waly.reply == nil {
                    waly.say(.init(text: question.message, style: .bubble))
                } else {
                    waly.note(question.message)
                }
            }
            func choose(_ title: String, _ run: @escaping @MainActor (Int) async -> Void) {
                model.walyQuestion = nil
                waly.prompt = nil
                waly.noteAnswer(title)
                waly.beginSetup(run)
            }
            waly.prompt = WalyController.WalyPrompt(
                message: question.message, acceptTitle: question.button, declineTitle: question.decline,
                accept: { choose(question.button, question.accept) },
                decline: { choose(question.decline, question.answer) },
                others: question.others.map { other in
                    WalyController.WalyAnswer(title: other.title) { choose(other.title, other.choose) }
                },
                question: question)
            Task { await waly.expandChat(focus: false) }
            return
        }
        model.pendingWalyQuestions.append(question)
        if model.waly == nil {
            model.waly = WalyReply(text: question.message, style: .bubble)
        }
        presentPendingQuestion(model: model, waly: waly, state: waly.state)
    }

    /// A background job's question uses the same chat path as `offer()`.
    @MainActor
    static func presentPendingQuestion(model: WorkspaceModel, waly: WalyController, state: WalyState) {
        guard let pending = model.pendingWalyQuestions.first else { return }
        guard !state.isListening, state != .thinking, state != .working, state != .needsYou else { return }
        guard model.walyQuestion == nil else { return }
        model.pendingWalyQuestions.removeFirst()
        if model.waly?.text == pending.message { model.waly = nil }
        offer(pending, model: model, waly: waly, session: waly.session)
    }

    /// Opens a named tool and/or sends the request to Orion, then has Waly follow the answer.
    /// Static so closures stored on the controller (`onSend`) can call it without capturing the view.
    /// `session` is the request's session. A newer summon keeps the send going; Esc on that session stops it.
    @MainActor
    static func sendToWaly(_ transcript: String, frame: FrameModel, waly: WalyController, session: Int,
                           model: WorkspaceModel, circles: [WalyCircle], pointedAt: WalyCircle? = nil,
                           extraAttachmentIDs: [String], forceChat: Bool = false) async {
        guard !waly.isStopped(session) else { return }
        let (tool, rest) = WalyIntent.parse(transcript)
        if let tool {
            model.request(tool)
            let opened = model.panes.tools.contains(tool)
            if !opened, model.panes.tools.count >= PaneLayout.maxPanes {
                waly.sayOwned(.pill("Close a pane first"), session: session)
            }
            if rest.isEmpty, circles.isEmpty, pointedAt == nil {
                if opened { waly.sayOwned(.pill("Opened \(tool.title)"), session: session) }
                waly.applyOwned(opened ? .done : .stuck, session: session)
                return
            }
        }
        WalyDevelopment.adoptRunningSite(frame: frame, model: model)
        let activePreview = model.activeDevelopmentPreview(roomID: frame.visibleStream?.roomID)
        let edit = forceChat ? nil : WalyDevelopment.editPrompt(rest, preview: activePreview, circles: circles)
        let preview = edit == nil ? nil : activePreview
        if let edit {
            let guidance: String?
            if edit.isEmpty {
                guidance = "Say “Edit the website” followed by the change you want."
            } else if frame.visibleStream?.buildCodeName == nil {
                guidance = "Paste the website’s GitHub link here and ask me to start the dev server first."
            } else {
                guidance = nil
            }
            if let guidance {
                waly.sayOwned(WalyReply(text: guidance, style: .bubble), session: session)
                waly.applyOwned(.needsYou, session: session)
                return
            }
        }
        let previewPath = preview.flatMap { _ in model.browserPageURL?.path(percentEncoded: true) }
        let body = WalyRequest.body(transcript: edit ?? rest, openTools: model.panes.tools,
                                    focused: model.focused, docsName: model.droppedFile?.lastPathComponent ?? model.docs.current?.title,
                                    circles: circles, previewPath: previewPath, stagedLink: model.stagedLink,
                                    pointedAt: pointedAt)
        WalyDebugLog.write("sending build=\(edit != nil) preview=\(activePreview != nil) body=\"\(body)\"")
        let known = Set(frame.visibleStream?.messages.map(\.id) ?? [])
        let (provider, chosen) = frame.selectedStreamModel
        let useSelectedModel = edit == nil || provider == "codex" || provider == "claude"
        let attachments = edit == nil ? model.pendingAttachmentIDs + extraAttachmentIDs : []
        guard !waly.isStopped(session) else { return }
        let sent = await frame.sendStream(body, provider: useSelectedModel ? provider : nil,
                                          model: useSelectedModel ? chosen : nil, attachmentIDs: attachments,
                                          starTaskID: preview?.starID, build: edit != nil)
        if sent, edit == nil { model.pendingAttachmentIDs.removeAll() }
        guard !waly.isStopped(session) else { return }
        guard sent else {
            let message = frame.errorMessage ?? "I couldn't send that. Tap ⌥ to try again"
            frame.errorMessage = nil
            waly.sayOwned(.pill(message), session: session)
            waly.applyOwned(.stuck, session: session)
            return
        }
        if edit != nil, let room = frame.visibleStream?.roomID {
            model.dismissWalyActions()
            model.websiteBuild = .init(roomID: room, knownMessages: known, body: body)
        } else if model.stagedLink != nil {
            model.dismissWalyActions()
        }
        // Planning can fail and hand the request to Orion's chat. That work is still an item.
        waly.showChatWork(session: session, request: transcript)
        waly.noteJobProgress(session: session, "Working…", speak: false)
        waly.applyOwned(.working, session: session)
        waly.track(knownMessageIDs: known, session: session)
        waly.observe(frame.visibleStream)
    }

    /// The companion action bubble. A question is answered in the capsule chat instead.
    static func showsActionLayer(stagedLink: Bool, developmentSetup: Bool, websiteBuild: Bool, docUndo: Bool) -> Bool {
        stagedLink || developmentSetup || websiteBuild || docUndo
    }

    private func canDropTool(at location: CGPoint) -> Bool {
        paneBounds.contains(location) && !paletteBounds.contains(location)
    }

    private func openTool(_ tool: WorkspaceTool, in model: WorkspaceModel) {
        model.clearFocus()
        rootFocused = true
        model.request(tool)
        if tool == .docs, model.panes.tools.contains(tool) { model.focused = .docs }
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
                        PaneInputObserver(onKey: { event in
                            guard tool == .docs, !frame.isShowingDialog, model.acceptsDocumentShortcuts else { return false }
                            let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
                            let key = event.characters(byApplyingModifiers: [])
                            if flags == .control, key == "\t" {
                                model.docs.cycle(.next)
                            } else if flags == [.command, .shift], key == "]" || key == "[" {
                                model.docs.cycle(key == "]" ? .next : .previous)
                            } else {
                                return false
                            }
                            return true
                        }) {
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
                    if item.tool == .browser, frame.currentProject?.id == projectID {
                        waly.anchor = waly.pointer
                    }
                    // Imported documents already have a local original. Avoid uploading
                    // them to chat or reading them again on the main actor.
                    guard case .file(let url) = item, model.documentImport == nil, model.droppedFile == url else { return }
                    if frame.currentProject?.id == projectID,
                       let id = await frame.stageStreamAttachment(url) {
                        model.pendingAttachmentIDs.append(id)
                    } else {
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
            DocsPane(frame: frame, docs: model.docs, importDocument: { model.importFile($0) },
                     isImportingDocument: model.documentImport != nil, documentImportMessage: model.documentImportMessage,
                     droppedFile: Binding(get: { model.droppedFile }, set: { model.droppedFile = $0 }),
                     droppedText: Binding(get: { model.droppedText }, set: { model.droppedText = $0 }))
        case .browser:
            BrowserPane(url: Binding(get: { model.browserURL }, set: { model.browse($0) }),
                        reload: model.browserReload, navigation: model.browserNavigation,
                        pageChanged: { [weak model] in model?.browserPageURL = $0 },
                        pageLoaded: { [weak model] in model?.loadedBrowserPageURL = $0 },
                        pageFailed: { [weak model] in model?.failedBrowserURL = $0 },
                        register: { [weak model] in model?.captures[.browser] = $0 })
        case .canvas:
            // CanvasBoard lays the web view out to fill the pane, so its frame is the web view's.
            Group {
                if usesNativeCanvas {
                    NativeCanvasHost(frame: frame)
                } else {
                    CanvasBoard(frame: frame, webView: webView, focusesWorkspaceScreen: true)
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(WorkspaceToolDrag.coordinateSpace)) } action: {
                canvasFrame.rect = $0
            }
            .background { CanvasSnapshotAnchor(box: canvasFrame) }
            .onAppear {
                // Captures the web view (or the native board) and the frame box, never `self`.
                let webView = webView
                let box = canvasFrame
                let frame = frame
                model.captures[.canvas] = WalyPaneCapture(screenID: { point in
                    if NativeCanvas.isOn {
                        return WalyCapture.nativeScreenID(at: point, pane: box.rect, frame: frame)
                    }
                    return try? await webView.callAsyncJavaScript(
                        "return window.__orionBoard?.screenAt?.(x, y) ?? null;",
                        arguments: ["x": point.x - box.rect.minX, "y": point.y - box.rect.minY],
                        in: nil, contentWorld: .page
                    ) as? String
                }, elementID: { rect, id in
                    guard NativeCanvas.isOn, let store = WalyCapture.board(in: frame),
                          let stream = frame.visibleStream else { return nil }
                    let local = rect.offsetBy(dx: -box.rect.minX, dy: -box.rect.minY)
                    let scene = WalyCapture.sceneRect(local, camera: store.camera)
                    return WalyCapture.screenBox(id: id, store: store, stream: stream, intersecting: scene)?.elementID
                }, selection: { rect, id in
                    let local = rect.offsetBy(dx: -box.rect.minX, dy: -box.rect.minY)
                    return await WalyCapture.designCircle(local, id: id, frame: frame, webView: webView)
                }) { rect in
                    if NativeCanvas.isOn {
                        return await WalyCapture.nativeCircle(in: rect, pane: box.rect, frame: frame, anchor: box.view)
                    }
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
private struct PaneInputObserver: NSViewRepresentable {
    let onKey: (NSEvent) -> Bool
    let onClick: () -> Void

    func makeNSView(context: Context) -> ObserverView { ObserverView() }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.onClick = onClick
        view.onKey = onKey
    }

    final class ObserverView: NSView {
        var onClick: (() -> Void)?
        var onKey: ((NSEvent) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
                guard let self, event.window === window, !isHiddenOrHasHiddenAncestor else { return event }
                if event.type == .keyDown {
                    return window?.isKeyWindow == true && onKey?(event) == true ? nil : event
                }
                if bounds.contains(convert(event.locationInWindow, from: nil)) {
                    onClick?()
                }
                return event
            }
        }
    }
}

/// A click-through view the size of the canvas pane, so a native circle can photograph that spot.
private struct CanvasSnapshotAnchor: NSViewRepresentable {
    let box: WalyFrameBox

    func makeNSView(context: Context) -> NSView {
        let view = PassThroughView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        box.view = view
    }

    final class PassThroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// The plain surface behind the workspace panes. Colour only, no shadows.
struct WorkspaceSurface: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        OrionColorRole.canvas.resolve(in: scheme)
            .accessibilityHidden(true)
    }
}
