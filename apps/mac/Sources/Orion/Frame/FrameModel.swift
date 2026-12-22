import AppKit
import Foundation
import Observation
import OrionAppCore
import SwiftUI
import UniformTypeIdentifiers

/// State for the native frame: the sidebar and project screen.
/// The Orion page owns the data (it posts a snapshot over the bridge); this
/// model draws from it and turns clicks into page commands.
@MainActor
@Observable
final class FrameModel {
    private(set) var snapshot: FrameSnapshot?
    private(set) var stream: StreamSnapshot?
    let buildPreview = BuildPreview()
    /// Reads a GitHub site's code into flows in the background (Canvas prototype flows, Part 3).
    let siteFlowMapper = SiteFlowMapper()
    /// One store for every Star. The canvas host is recreated with the view, so the store lives here.
    let checkpoints = CheckpointStore()
    let checkpointing: CheckpointCoordinator
    @ObservationIgnored private(set) lazy var previewEditor = PreviewEditor(
        helper: PreviewEditHelper(node: buildPreview.nodeURL),
        root: { [weak self] starID in self?.buildPreview.worktree(for: starID) },
        lockReason: { [weak self] starID in self?.previewEditLockReason(starID) },
        send: { [weak self] body, starID in
            guard let self, self.previewEditLockReason(starID) == nil else { return false }
            await self.checkpointing.beforeBuild(starID)
            let choice = self.selectedStreamModel
            let usesBuildProvider = choice.provider == "codex" || choice.provider == "claude"
            return await self.sendStream(body, provider: usesBuildProvider ? choice.provider : nil,
                                         model: usesBuildProvider ? choice.model : nil, starTaskID: starID, build: true)
        },
        beforeWrite: { [weak self] starID in
            await self?.checkpointing.beforeEdit(starID)
        })

    func previewEditLockReason(_ starID: String) -> String? {
        guard let star = visibleStream?.stars.first(where: { $0.id == starID }),
              buildPreview.runningURL(for: starID) != nil else {
            return String(localized: "The preview isn't running.")
        }
        if star.status == .working || star.status == .needs_you || star.build?.approval != nil {
            return String(localized: "This Star is still building. Edit once it finishes.")
        }
        return nil
    }

    struct CanvasPreview: Identifiable, Equatable {
        let id: String
        let title: String
        let url: URL
    }

    private var previewStars: [String: [String: CanvasPreview]] = [:]
    private var externallyRunningPreviewIDs: Set<String> = []
    private(set) var canvasPreviewFocus: (starID: String, requestID: UUID)?

    var canvasPreviews: [CanvasPreview] {
        let room: String? = if isClassicProjectView {
            projectPanel == .canvas ? snapshot?.currentRoomID : nil
        } else if let project = currentProject, workspaces[project.id]?.panes.tools.contains(.canvas) == true {
            workspaceCanvasRoomID
        } else {
            nil
        }
        guard let room, let stars = previewStars[room] else { return [] }
        return stars.keys.sorted().compactMap { id in
            guard let preview = stars[id] else { return nil }
            if let url = buildPreview.runningURL(for: id) {
                return CanvasPreview(id: id, title: preview.title, url: url)
            }
            return externallyRunningPreviewIDs.contains(id) ? preview : nil
        }
    }

    func previewBuildInCanvas(_ starID: String) async {
        guard let stream = visibleStream, stream.stars.contains(where: { $0.id == starID }),
              let url = await buildPreview.start(starID) else { return }
        showBuildInCanvas(starID, roomID: stream.roomID, liveURL: url)
    }

    @discardableResult
    func showBuildInCanvas(_ starID: String, roomID: String, liveURL: URL) -> Bool {
        guard let stream = visibleStream, stream.roomID == roomID,
              let star = stream.stars.first(where: { $0.id == starID }) else { return false }
        if isClassicProjectView {
            if projectPanel != .canvas { togglePanel(.canvas) }
            canvasStarID = starID
            canvasScreenID = nil
        } else {
            let model = workspace(for: stream.projectID)
            model.request(.canvas)
            guard model.panes.tools.contains(.canvas) else { return false }
        }
        previewStars[roomID, default: [:]][starID] = .init(id: starID, title: star.title, url: liveURL)
        if buildPreview.runningURL(for: starID) == nil {
            externallyRunningPreviewIDs.insert(starID)
        } else {
            externallyRunningPreviewIDs.remove(starID)
        }
        workspaceScreenFocus = nil
        canvasPreviewFocus = (starID, UUID())
        return true
    }

    private(set) var workspaceScreenFocus: (roomID: String, screenID: String, requestID: UUID)?

    /// A design screen whose current version just changed. Canvas reopens stale pages and, when
    /// `reveal` is set, shows that screen on its folded card.
    struct PromotedScreen: Equatable {
        var roomID: String
        var screenID: String
        var versionID: String
        var reveal: Bool
        var requestID: UUID
    }

    private(set) var promotedScreen: PromotedScreen?
    /// Promoted versions a late snapshot must not paint over with the copy it still has.
    private var versionPins: [DesignVersionRefresh.VersionPin] = []

    func focusWorkspaceScreen(_ screenID: String, roomID: String) {
        guard visibleStream?.roomID == roomID else { return }
        canvasPreviewFocus = nil
        workspaceScreenFocus = (roomID, screenID, UUID())
    }

    /// Remembers `versionID` as the screen's current version and asks Canvas to draw it.
    /// `reveal` also fits the card and, when the card is folded, shows this screen on it.
    func notePromotedDesign(screenID: String, versionID: String, roomID: String, reveal: Bool) {
        guard visibleStream?.roomID == roomID, !versionID.isEmpty else { return }
        let previous = stream?.screens.first { $0.id.lowercased() == screenID.lowercased() }?.versionID
        if previous?.lowercased() != versionID.lowercased() {
            versionPins.removeAll { $0.screenID.lowercased() == screenID.lowercased() }
            versionPins.append(.init(screenID: screenID, previous: previous, promoted: versionID))
            if let current = stream {
                stream = current.replacingVersion(of: screenID, with: versionID)
            }
        }
        promotedScreen = PromotedScreen(roomID: roomID, screenID: screenID, versionID: versionID, reveal: reveal, requestID: UUID())
        if reveal { focusWorkspaceScreen(screenID, roomID: roomID) }
    }

    /// The page's current design versions, after it re-reads them. Empty when the page has no such call.
    func designVersions(roomID: String) async -> [String: String] {
        guard visibleStream?.roomID == roomID, let commander else { return [:] }
        guard let json = await commander.callString(
            """
            const stream = window.__orionStream;
            if (!stream?.designVersions) return "[]";
            const rows = await stream.designVersions({ roomId });
            return JSON.stringify(Array.isArray(rows) ? rows : []);
            """,
            arguments: ["roomId": roomID]),
              let data = json.data(using: .utf8),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [:] }
        var versions: [String: String] = [:]
        for row in rows {
            guard let id = row["id"] as? String, let version = row["versionId"] as? String, !version.isEmpty else { continue }
            versions[id.lowercased()] = version
        }
        return versions
    }

    func startWalyDrawing(roomID: String, instruction: String) async -> WalyDrawingStatus {
        guard visibleStream?.roomID == roomID, let commander else { return .parse(nil) }
        return await commander.callWalyDrawing(
            "return await window.__orionStream?.startDrawing?.({roomId, instruction});",
            arguments: ["roomId": roomID, "instruction": instruction]
        )
    }

    func applyWalyDrawing(roomID: String, taskID: String) async -> WalyDrawingStatus {
        guard workspaceCanvasRoomID == roomID, let commander else { return .parse(nil) }
        return await commander.callWalyDrawing(
            """
            const board = window.__orionBoard;
            if (board?.roomId !== roomId || !board.applyWalyDrawing) return { status: "pending" };
            return await board.applyWalyDrawing(roomId, taskId);
            """,
            arguments: ["roomId": roomID, "taskId": taskID]
        )
    }

    func startWalyDoc(roomID: String, request: String, current: WorkspaceDoc?) async -> WalyDocStatus {
        guard visibleStream?.roomID == roomID, let commander else { return .parse(nil) }
        let project = String((currentProject?.name ?? "").prefix(200))
        var draft: any Sendable = NSNull()
        if let current {
            // Avoid copying large imports through WebKit. The server checks the complete encoded request.
            guard current.title.utf16.count + current.body.utf16.count + (current.html?.utf16.count ?? 0) <= 20_000 else {
                return .failed("This draft is too long for Waly to revise in one pass.")
            }
            var fields = ["title": current.title, "markdown": current.body]
            fields["html"] = current.html
            draft = fields
        }
        return await commander.callWalyDoc(
            """
            return await window.__orionStream?.walyDoc?.({
              roomId, request, project, current: current ?? undefined
            });
            """,
            arguments: ["roomId": roomID, "request": request, "project": project,
                        "current": draft]
        )
    }

    func walyDocStatus(roomID: String, taskID: String) async -> WalyDocStatus {
        guard visibleStream?.roomID == roomID, let commander else { return .parse(nil) }
        return await commander.callWalyDoc(
            """
            return (await window.__orionStream?.walyDocStatus?.({roomId, taskId})) ?? { status: "pending" };
            """,
            arguments: ["roomId": roomID, "taskId": taskID]
        )
    }

    func startWalyDesign(roomID: String, instruction: String, name: String?, screenID: String?,
                         versionID: String? = nil, brief: String? = nil, circles: [ScreenCircle] = [],
                         stepScoped: Bool = false, requestType: String? = nil,
                         variationCount: Int? = nil) async -> WalyDesignStatus {
        guard visibleStream?.roomID == roomID, let commander else { return .parse(nil) }
        guard let data = try? JSONEncoder().encode(circles),
              let selections = String(data: data, encoding: .utf8) else { return .parse(nil) }
        return await commander.callWalyDesign(
            """
            return await window.__orionStream?.designScreen?.({
              roomId, instruction, name: name ?? undefined, screenId: screenId ?? undefined,
              editContext: screenId ? { versionId: versionId ?? undefined, brief: brief ?? undefined,
                                        stepScoped, circles: JSON.parse(selections) } : undefined,
              requestType: requestType ?? undefined, variationCount: variationCount ?? undefined
            });
            """,
            arguments: ["roomId": roomID, "instruction": instruction, "name": name ?? NSNull(), "screenId": screenID ?? NSNull(),
                        "versionId": versionID ?? NSNull(), "brief": brief ?? NSNull(), "selections": selections, "stepScoped": stepScoped,
                        "requestType": requestType ?? NSNull(), "variationCount": variationCount ?? NSNull()]
        )
    }

    func walyDesignStatus(roomID: String, taskID: String) async -> WalyDesignStatus {
        guard visibleStream?.roomID == roomID, let commander else { return .parse(nil) }
        return await commander.callWalyDesign(
            """
            return (await window.__orionStream?.designStatus?.({roomId, taskId})) ?? { status: "pending" };
            """,
            arguments: ["roomId": roomID, "taskId": taskID]
        )
    }

    /// Asks the page to plan a flow. The doc is sent apart from the request so the plan
    /// can read up to 12,000 characters of it.
    func startWalyDesignFlow(roomID: String, instruction: String, docTitle: String?, docText: String?) async -> WalyDesignFlowStatus {
        guard visibleStream?.roomID == roomID, let commander else { return .parse(nil) }
        return await commander.callWalyDesignFlow(
            """
            return await window.__orionStream?.designFlow?.({
              roomId, instruction, docTitle: docTitle ?? undefined, docText: docText ?? undefined
            });
            """,
            arguments: ["roomId": roomID, "instruction": instruction,
                        "docTitle": docTitle ?? NSNull(), "docText": docText ?? NSNull()]
        )
    }

    func walyDesignFlowStatus(roomID: String, flowID: String) async -> WalyDesignFlowStatus {
        guard visibleStream?.roomID == roomID, let commander else { return .parse(nil) }
        return await commander.callWalyDesignFlow(
            """
            return (await window.__orionStream?.designFlowStatus?.({roomId, flowId})) ?? { status: "planning" };
            """,
            arguments: ["roomId": roomID, "flowId": flowID]
        )
    }

    /// Saves the site map a Build read for one Star. True only when the page says it saved.
    func saveSiteFlows(roomID: String, starID: String, flowsJSON: String) async -> Bool {
        guard visibleStream?.roomID == roomID, let commander else { return false }
        let status = await commander.callString(
            """
            const stream = window.__orionStream;
            if (!stream?.saveSiteFlows) return null;
            const result = await stream.saveSiteFlows({ roomId, starId, flows: JSON.parse(flowsJSON) });
            return result?.status ?? null;
            """,
            arguments: ["roomId": roomID, "starId": starID, "flowsJSON": flowsJSON]
        )
        return status == "saved"
    }

    func openBuildInBrowser(_ starID: String) async {
        guard let url = await buildPreview.start(starID) else { return }
        NSWorkspace.shared.open(url)
    }

    var projectPanel: ProjectPanel?
    var isCanvasExpanded = false
    private(set) var canvasStarID: String?
    private(set) var canvasScreenID: String?
    /// The width the person dragged the To-do / Constellations / Star / Artifacts panel to.
    /// One value for all of them; saved across launches. Use
    /// `detailSplit(detailWidth:)` to draw, which keeps it in range. Saved
    /// only when a drag ends (`finishSidePanelDrag`).
    private(set) var preferredSidePanelWidth: Double =
        PanelWidth.resolveStored(UserDefaults.standard.object(forKey: FrameModel.sidePanelWidthKey)) {
        didSet { UserDefaults.standard.set(preferredSidePanelWidth, forKey: Self.sidePanelWidthKey) }
    }
    /// The width being dragged to right now; drawn instead of the saved one
    /// until the drag ends.
    private(set) var liveSidePanelWidth: Double?
    @ObservationIgnored private var sidePanelDrag = PanelResizeDrag()
    private static let sidePanelWidthKey = "orion.sidePanelWidth"

    /// A move of the panel-edge drag (see `PanelResizeDrag`).
    func changeSidePanelDrag(startLocationX: Double, translation: Double, detailWidth: Double) {
        let shown = DetailSplit(detailWidth: detailWidth,
                                panel: .side(preferredWidth: preferredSidePanelWidth)).panelWidth
        if let width = sidePanelDrag.change(startLocationX: startLocationX, translation: translation,
                                            shownWidth: shown, detailWidth: detailWidth) {
            liveSidePanelWidth = width
        }
    }

    /// The drag ended or was cancelled: save the dragged width (a click saves nothing).
    func finishSidePanelDrag() {
        if let width = sidePanelDrag.end() { preferredSidePanelWidth = width }
        liveSidePanelWidth = nil
    }

    var isDraggingSidePanel: Bool { liveSidePanelWidth != nil }
    var openStarID: String?
    private var sidebarWasOpenBeforeCanvas: Bool?
    @ObservationIgnored private var panelByProject: [String: ProjectPanel] = [:]
    @ObservationIgnored private var starByProject: [String: String] = [:]
    var modelByProject: [String: String] = [:]
    var selectedModelByProject: [String: String] = [:]
    /// Set the moment a sidebar place is clicked, so the highlight moves
    /// before the page answers. Cleared only when a snapshot confirms that place —
    /// clearing on every snapshot made the highlight flash back to the old row.
    private(set) var pendingDestination: FrameDestination?
    var errorMessage: String?
    var isCreatingProject = false
    /// Project the Edit Project dialog (logo + name) is open for.
    var editingProject: FrameProject?
    /// Bumped when a company logo changes, so every project mark redraws.
    var logoRevision = 0
    /// Project the Delete dialog is open for.
    var deletingProject: FrameProject?
    var documentAction: DocumentAction?

    /// Whether one of Orion's dialogs is over the window.
    var isShowingDialog: Bool {
        isCreatingProject || editingProject != nil || deletingProject != nil || documentAction != nil
    }
    /// Whether the person wants the sidebar open (the toggle by the traffic
    /// lights, View ▸ Hide Sidebar, ⌃⌘S).
    var isSidebarOpen = true

    var showsWorkspace: Bool { currentProject != nil && !isClassicProjectView }
    var showsSidebar: Bool { isAvailable && isSidebarOpen && !showsWorkspace }

    /// Hide or show the sidebar. Used by the toolbar button and ⌃⌘S.
    func toggleSidebar() {
        guard isAvailable, !showsWorkspace else { return }
        isSidebarOpen.toggle()
    }

    @ObservationIgnored private var workspaces: [String: WorkspaceModel] = [:]

    /// Each project keeps its own open panes while the app runs.
    func workspace(for projectID: String) -> WorkspaceModel {
        if let existing = workspaces[projectID] { return existing }
        let model = WorkspaceModel(projectID: projectID)
        workspaces[projectID] = model
        return model
    }

    private static let classicProjectsKey = "classicViewProjectIDs"
    private(set) var classicProjectIDs: Set<String> = [] {
        didSet { UserDefaults.standard.set(Array(classicProjectIDs), forKey: Self.classicProjectsKey) }
    }

    /// The old chat screen, kept as a safety net while the workspace replaces it.
    var isClassicProjectView: Bool {
        get { currentProject.map { classicProjectIDs.contains($0.id) } ?? false }
        set {
            guard newValue != isClassicProjectView, let id = currentProject?.id else { return }
            if newValue {
                classicProjectIDs.insert(id)
                guard let snapshot, snapshot.destination == .project(id) else { return }
                if projectPanel == .canvas {
                    sidebarWasOpenBeforeCanvas = isSidebarOpen
                    isSidebarOpen = false
                }
                if let room = snapshot.currentRoomID {
                    let tab = canvasTab(visible: projectPanel == .canvas)
                    navigate(to: "/\(snapshot.workspaceID)/rooms/\(room)?tab=\(tab)")
                }
            } else {
                classicProjectIDs.remove(id)
                if let sidebarWasOpenBeforeCanvas {
                    isSidebarOpen = sidebarWasOpenBeforeCanvas
                    self.sidebarWasOpenBeforeCanvas = nil
                }
            }
        }
    }

    let localCompiler = LocalCompiler()
    @ObservationIgnored var liveHTTP = CanvasHTTP(baseURL: AppConfig.baseURL(info: Bundle.main.infoDictionary, defaults: .standard))
    @ObservationIgnored weak var commander: (any FrameCommanding)?
    /// Which chat each project was last showing, so switching projects
    /// returns to it instead of always reopening Main.
    @ObservationIgnored private var didReportTimeZone = false
    @ObservationIgnored private var timeZoneObserver: (any NSObjectProtocol)?

    init() {
        let store = checkpoints
        let preview = buildPreview
        checkpointing = CheckpointCoordinator(
            store: store,
            worktree: { preview.worktree(for: $0) },
            clock: { Date.now }
        )
        classicProjectIDs = Set(UserDefaults.standard.stringArray(forKey: Self.classicProjectsKey) ?? [])
        timeZoneObserver = NotificationCenter.default.addObserver(
            forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.reportTimeZone() }
        }
    }

    /// How a project's detail column `detailWidth` wide is shared between the
    /// chat and the open panel. The project screen, the panel divider and the
    /// panel title in the header all use this, so they agree to the point.
    func detailSplit(detailWidth: Double) -> DetailSplit {
        let panel: DetailSplit.Panel? = switch projectPanel {
        case .todo, .star, .artifacts: .side(preferredWidth: liveSidePanelWidth ?? preferredSidePanelWidth)
        case .canvas: isCanvasExpanded ? .canvasExpanded : .canvas
        case nil: nil
        }
        return DetailSplit(detailWidth: detailWidth, panel: panel)
    }

    var isAvailable: Bool { snapshot != nil }
    var destination: FrameDestination? { pendingDestination ?? snapshot?.destination }

    /// The sidebar's selection. Writing it opens that place.
    var sidebarSelection: FrameDestination? {
        get { destination }
        set { if let newValue { open(newValue) } }
    }

    var currentProject: FrameProject? {
        guard case .project(let id) = destination else { return nil }
        return snapshot?.projects.first { $0.id == id }
    }

    var currentTabs: [FrameTab] {
        guard let snapshot, let project = currentProject else { return [] }
        return snapshot.tabs(in: project.id)
    }

    /// The tab bar's selection. Writing it opens that chat.
    var tabSelection: String? {
        get { snapshot?.currentRoomID }
        set { if let newValue { openTab(newValue) } }
    }

    var isShowingError: Bool {
        get { errorMessage != nil }
        set { if !newValue { errorMessage = nil } }
    }

    func chatCount(for project: FrameProject) -> Int {
        snapshot?.tabs.count { $0.projectID == project.id } ?? 0
    }

    var visibleStream: StreamSnapshot? {
        guard let stream, let snapshot, stream.roomID == snapshot.currentRoomID,
              stream.projectID == currentProject?.id else { return nil }
        return stream
    }

    func updateStream(_ value: StreamSnapshot) {
        if stream?.roomID != value.roomID {
            versionPins = []
            promotedScreen = nil
        }
        let merged = DesignVersionRefresh.apply(versionPins, to: value)
        versionPins = merged.pins
        stream = merged.snapshot
        localCompiler.prepare(stream: merged.snapshot, http: liveHTTP)
    }

    /// Only route the board once the bridge confirms the room for the selected project.
    var workspaceCanvasRoomID: String? {
        guard !isClassicProjectView, let projectID = currentProject?.id,
              let snapshot, snapshot.destination == .project(projectID) else { return nil }
        return snapshot.currentRoomID
    }

    /// The workspace pane shares the board's web route while Classic keeps its own panel state.
    func setWorkspaceCanvas(_ visible: Bool) {
        guard let workspaceID = snapshot?.workspaceID, let room = workspaceCanvasRoomID else { return }
        let tab = canvasTab(visible: visible)
        navigate(to: "/\(workspaceID)/rooms/\(room)?tab=\(tab)")
    }

    /// The page's tab while a Canvas is shown or hidden. "user-flows" mounts the web
    /// Canvas, so with the native board on the page stays on the conversation and the
    /// two never save the same board.
    func canvasTab(visible: Bool) -> String {
        visible && !NativeCanvas.isOn ? "user-flows" : "conversation"
    }

    /// The switch flipped while the classic Canvas panel is open: keep the panel, its
    /// Star and its screen, and move the page to the tab that board needs.
    func rerouteProjectCanvas() {
        guard projectPanel == .canvas, let snapshot, let room = snapshot.currentRoomID else { return }
        navigate(to: "/\(snapshot.workspaceID)/rooms/\(room)?tab=\(canvasTab(visible: true))")
    }

    /// Board pictures go to the Inspiration library. The app hands in its uploader at
    /// launch; until then (and in tests) nothing uploads or loads.
    @ObservationIgnored var boardImages = BoardImages(upload: { _, _ in nil }, fetch: { _ in nil })
    @ObservationIgnored private lazy var boardSource = NativeCanvas.boardSource(page: self)
    @ObservationIgnored private var boardStores: [String: BoardStore] = [:]

    /// One native board per chat, kept while the app runs so undo and the camera survive switching away.
    func boardStore(for roomID: String) -> BoardStore {
        if let store = boardStores[roomID] { return store }
        let site = AppConfig.origin(of: AppConfig.baseURL(info: Bundle.main.infoDictionary, defaults: .standard)).host() ?? ""
        let saved = BoardItemSyncStore(defaults: .standard, site: site, roomID: roomID) { [weak self] in
            self?.visibleStream?.currentUserID
        }
        let store = BoardStore(roomID: roomID, source: boardSource, itemStorage: saved)
        boardStores[roomID] = store
        return store
    }

    /// Opens `panel`, or closes it when it's already open. A Star lives inside
    /// Constellations, so the Constellations icon while a Star is open goes
    /// back to the list rather than closing the panel.
    func togglePanel(_ panel: ProjectPanel) {
        canvasPreviewFocus = nil
        let next: ProjectPanel? = projectPanel == panel ? nil : panel
        let enteringCanvasFromStar = next == .canvas && projectPanel == .star ? openStarID : nil
        if projectPanel == .canvas, next != .canvas {
            if let sidebarWasOpenBeforeCanvas { isSidebarOpen = sidebarWasOpenBeforeCanvas }
            sidebarWasOpenBeforeCanvas = nil
        } else if projectPanel != .canvas, next == .canvas {
            sidebarWasOpenBeforeCanvas = isSidebarOpen
            isSidebarOpen = false
        }
        projectPanel = next
        canvasStarID = next == .canvas ? enteringCanvasFromStar : nil
        canvasScreenID = nil
        if next != .canvas { isCanvasExpanded = false }
        if next != .star { openStarID = nil }
        if let projectID = currentProject?.id {
            panelByProject[projectID] = next
            if next != .star { starByProject[projectID] = nil }
        }
        guard let snapshot else { return }
        let tab = canvasTab(visible: projectPanel == .canvas)
        if let room = snapshot.currentRoomID { navigate(to: "/\(snapshot.workspaceID)/rooms/\(room)?tab=\(tab)") }
    }

    func openStar(_ id: String) {
        guard visibleStream?.stars.contains(where: { $0.id == id }) == true else { return }
        if projectPanel == .canvas {
            canvasPreviewFocus = nil
            canvasStarID = id
            canvasScreenID = nil
            return
        }
        if projectPanel == .canvas, let sidebarWasOpenBeforeCanvas {
            isSidebarOpen = sidebarWasOpenBeforeCanvas
            self.sidebarWasOpenBeforeCanvas = nil
        }
        openStarID = id
        projectPanel = .star
        isCanvasExpanded = false
        if let projectID = currentProject?.id {
            panelByProject[projectID] = .star
            starByProject[projectID] = id
        }
    }

    func showProjectCanvas() {
        guard projectPanel == .canvas else { return }
        canvasPreviewFocus = nil
        canvasStarID = nil
        canvasScreenID = nil
    }

    func openScreenInCanvas(_ id: String) {
        canvasPreviewFocus = nil
        if projectPanel != .canvas { togglePanel(.canvas) }
        canvasStarID = nil
        canvasScreenID = id
    }

    @discardableResult
    func retryDesignProposal(_ messageID: String) async -> Bool {
        guard let stream = visibleStream else { return false }
        return await perform(
            "const f = window.__orionStream; return f ? await f.retryDesignProposal({roomId, messageId}) : null;",
            arguments: ["roomId": stream.roomID, "messageId": messageID]
        )
    }

    @discardableResult
    func renameStar(_ id: String, to title: String) async -> Bool {
        guard let stream = visibleStream else { return false }
        return await perform(
            "const f = window.__orionStream; return f ? await f.renameStar({roomId, taskId, title}) : null;",
            arguments: ["roomId": stream.roomID, "taskId": id, "title": title]
        )
    }

    @discardableResult
    func setMessageStars(_ messageID: String, star: StreamStar?, mode: String) async -> Bool {
        guard let stream = visibleStream else { return false }
        return await perform(
            "const f = window.__orionStream; return f ? await f.setMessageStars({roomId, messageId, taskId, title, mode}) : null;",
            arguments: ["roomId": stream.roomID, "messageId": messageID,
                        "taskId": star?.id ?? NSNull(), "title": star?.title ?? NSNull(), "mode": mode]
        )
    }

    @discardableResult
    func setStarConstellation(_ id: String, title: String, name: String?) async -> Bool {
        guard let stream = visibleStream else { return false }
        return await perform(
            "const f = window.__orionStream; return f ? await f.setStarConstellation({roomId, taskId, title, name}) : null;",
            arguments: ["roomId": stream.roomID, "taskId": id, "title": title, "name": name ?? NSNull()]
        )
    }

    @discardableResult
    func renameConstellation(_ currentName: String, to nextName: String) async -> Bool {
        guard let stream = visibleStream else { return false }
        return await perform(
            "const f = window.__orionStream; return f ? await f.renameConstellation({roomId, currentName, nextName}) : null;",
            arguments: ["roomId": stream.roomID, "currentName": currentName, "nextName": nextName]
        )
    }

    func stageStreamAttachment(_ url: URL) async -> String? {
        guard let stream = visibleStream, let commander else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count <= 10_000_000 else {
            errorMessage = "That file is too large or could not be read."
            return nil
        }
        let mimeType = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)?.preferredMIMEType
            ?? "application/octet-stream"
        let result = await commander.callFrame(
            "const f = window.__orionStream; return f ? await f.stage({roomId, name, mimeType, base64}) : null;",
            arguments: ["roomId": stream.roomID, "name": url.lastPathComponent,
                        "mimeType": mimeType, "base64": data.base64EncodedString()]
        )
        switch result {
        case .ok(let path): return path?.split(separator: "/").last.map(String.init)
        case .failed(let message): errorMessage = message
        case .unavailable: errorMessage = "Orion isn't ready yet. Try again."
        }
        return nil
    }

    func discardStreamAttachment(_ id: String) async {
        guard let stream = visibleStream, let commander else { return }
        _ = await commander.callFrame(
            "const f = window.__orionStream; return f ? await f.discard({roomId, attachmentId}) : null;",
            arguments: ["roomId": stream.roomID, "attachmentId": id]
        )
    }

    /// The provider and model the composer would send with for the current
    /// project: the user's pick, else the device's default.
    var selectedStreamModel: (provider: String?, model: String?) {
        guard let stream = visibleStream else { return (nil, nil) }
        let selected = modelByProject[stream.projectID] ?? stream.defaultProvider
        let choice = stream.choices.first(where: { $0.provider == selected }) ?? stream.choices.first
        return (choice?.provider, selectedModelByProject[stream.projectID] ?? choice?.defaultModel)
    }

    func sendStream(_ body: String, provider: String?, model: String?, attachmentIDs: [String] = [],
                    starTaskID: String? = nil, build: Bool = false) async -> Bool {
        guard let stream = visibleStream else { return false }
        let result = await call(
            "const f = window.__orionStream; return f ? await f.post({roomId, body, providerOverride, modelOverride, attachmentIds, starTaskId, starTitle, build}) : null;",
            arguments: ["roomId": stream.roomID, "body": body,
                        "providerOverride": provider ?? NSNull(), "modelOverride": model ?? NSNull(),
                        "attachmentIds": attachmentIDs, "starTaskId": starTaskID ?? NSNull(), "build": build,
                        "starTitle": stream.stars.first(where: { $0.id == starTaskID })?.title ?? NSNull()]
        )
        return result.succeeded
    }

    func linkBuildFolder(provider: String?) async -> Bool {
        guard let roomID = visibleStream?.roomID else { return false }
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = false
        guard await picker.begin() == .OK, let folder = picker.url,
              visibleStream?.roomID == roomID else { return false }
        do {
            let meld = buildPreview.meldRoot
            guard let deviceID = localBuildDeviceID else {
                errorMessage = "Connect this Mac before linking a local folder."
                return false
            }
            let selection = UUID().uuidString.lowercased()
            let directory = meld.appending(path: "engine/selections", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let record = directory.appending(path: "\(selection).json")
            try JSONEncoder().encode(["root": folder.path]).write(to: record, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: record.path)
            let result = await linkBuildCode(roomID: roomID, provider: provider, deviceID: deviceID,
                                             target: ["kind": "folder", "localSelectionId": selection])
            if !result { try? FileManager.default.removeItem(at: record) }
            return result
        } catch {
            errorMessage = "Connect this Mac before linking a local folder."
            return false
        }
    }

    var localBuildDeviceID: String? {
        struct DeviceConfig: Decodable { let deviceId: UUID }
        let url = buildPreview.meldRoot.appending(path: "config.json")
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(DeviceConfig.self, from: data) else { return nil }
        return config.deviceId.uuidString.lowercased()
    }

    func linkGitHubBuildCode(_ repository: String, create: Bool, provider: String?, deviceID: String? = nil) async -> Bool {
        guard let roomID = visibleStream?.roomID else { return false }
        return await linkBuildCode(roomID: roomID, provider: provider, deviceID: deviceID,
                                   target: ["kind": create ? "new_github" : "github", "repository": repository])
    }

    private func linkBuildCode(roomID: String, provider: String?, deviceID: String?, target: [String: String]) async -> Bool {
        let result = await call(
            "const f = window.__orionStream; return f?.linkBuildCode ? await f.linkBuildCode({roomId, provider, deviceId: deviceId ?? undefined, target}) : null;",
            arguments: ["roomId": roomID, "provider": provider ?? NSNull(), "deviceId": deviceID ?? NSNull(), "target": target]
        )
        return result.succeeded
    }

    func answerBuildApproval(starID: String, requestID: String, approve: Bool) async -> Bool {
        guard let stream = visibleStream else { return false }
        let result = await call(
            "const f = window.__orionStream; return f?.answerBuildApproval ? await f.answerBuildApproval({roomId, starTaskId, requestId, decision}) : null;",
            arguments: ["roomId": stream.roomID, "starTaskId": starID, "requestId": requestID, "decision": approve ? "accept" : "decline"]
        )
        return result.succeeded
    }

    /// Waits a little longer than the website's 30 s routing wait, so the website's own
    /// fallback (which also cancels the bot's task) is what normally ends a slow request.
    func routeWalyAction(_ transcript: String, context: String, roomID: String) async -> WalyActionChoice {
        guard visibleStream?.roomID == roomID, let commander else { return .fallback }
        return await commander.callWalyAction(
            """
            const stream = window.__orionStream;
            if (!stream?.walyAction) return "fallback";
            let timer;
            try {
              return await Promise.race([
                stream.walyAction({roomId, transcript, context}),
                new Promise(resolve => { timer = setTimeout(() => resolve("fallback"), 31000); }),
              ]);
            } finally {
              clearTimeout(timer);
            }
            """,
            arguments: ["roomId": roomID, "transcript": transcript, "context": context]
        )
    }

    /// One plan from the step task. Nil when the page, the task, or the plan can't be read,
    /// which asks the owner instead of guessing.
    func routeWalyStep(request: String, snapshot: String, historyJSON: String, roomID: String,
                       check: String? = nil) async -> WalyStepPlan? {
        guard visibleStream?.roomID == roomID, let commander else { return nil }
        return await commander.callWalyStep(
            """
            const stream = window.__orionStream;
            if (!stream?.walyStep) return null;
            let history = [];
            try { history = JSON.parse(historyJson); } catch { return null; }
            if (!Array.isArray(history)) return null;
            let timer;
            try {
              return await Promise.race([
                stream.walyStep({roomId, request, snapshot, history, check}),
                new Promise(resolve => { timer = setTimeout(() => resolve(null), 91000); }),
              ]);
            } finally {
              clearTimeout(timer);
            }
            """,
            arguments: ["roomId": roomID, "request": request, "snapshot": snapshot,
                        "historyJson": historyJSON, "check": check ?? NSNull()]
        )
    }

    func routeStream(_ body: String, provider: String?) async -> StarRouteChoice {
        guard let stream = visibleStream, let commander else { return .new }
        let stars = stream.stars.sorted { $0.createdAt > $1.createdAt }.prefix(5)
            .map { ["id": $0.id, "title": $0.title] }
        return await commander.callStarRoute(
            "const f = window.__orionStream; return f ? await f.route({roomId, body, providerOverride, stars}) : null;",
            arguments: ["roomId": stream.roomID, "body": body,
                        "providerOverride": provider ?? NSNull(), "stars": stars]
        )
    }

    // MARK: Page → frame

    func update(_ snapshot: FrameSnapshot) {
        let oldProjectID: String? = if case .project(let id) = self.snapshot?.destination { id } else { nil }
        let newProjectID: String? = if case .project(let id) = snapshot.destination { id } else { nil }
        if oldProjectID != newProjectID {
            if projectPanel == .canvas, let sidebarWasOpenBeforeCanvas {
                isSidebarOpen = sidebarWasOpenBeforeCanvas
                self.sidebarWasOpenBeforeCanvas = nil
            }
            projectPanel = newProjectID.flatMap { panelByProject[$0] }
            canvasStarID = nil
            canvasScreenID = nil
            openStarID = newProjectID.flatMap { starByProject[$0] }
            if projectPanel == .canvas, let newProjectID, classicProjectIDs.contains(newProjectID) {
                sidebarWasOpenBeforeCanvas = isSidebarOpen
                isSidebarOpen = false
            }
        } else if self.snapshot?.currentRoomID != snapshot.currentRoomID {
            canvasStarID = nil
            canvasScreenID = nil
            if projectPanel == .star {
                projectPanel = .todo
                openStarID = nil
                if let newProjectID {
                    panelByProject[newProjectID] = .todo
                    starByProject[newProjectID] = nil
                }
            }
        }
        self.snapshot = snapshot
        if pendingDestination == snapshot.destination {
            pendingDestination = nil
        }
        if !didReportTimeZone {
            didReportTimeZone = true
            Task { await reportTimeZone() }
        }
    }

    /// Signed out (or on a page outside Orion's frame): hide the sidebar.
    func pageDidLeaveFrame() {
        localCompiler.leaveFrame()
        previewEditor.stop()
        buildPreview.stop()
        previewStars.removeAll()
        canvasPreviewFocus = nil
        snapshot = nil
        pendingDestination = nil
        stream = nil
        versionPins = []
        promotedScreen = nil
        projectPanel = nil
        openStarID = nil
        canvasStarID = nil
        canvasScreenID = nil
        sidebarWasOpenBeforeCanvas = nil
        panelByProject.removeAll()
        starByProject.removeAll()
    }

    // MARK: Frame → page

    func open(_ destination: FrameDestination) {
        guard let snapshot, destination != self.destination else { return }
        pendingDestination = destination
        if case .project(let id) = destination,
           let roomID = snapshot.tabs(in: id).first?.id {
            // Straight to the chat it was last on, else its first (Main).
            navigate(to: "/\(snapshot.workspaceID)/rooms/\(roomID)")
        } else {
            navigate(to: destination.path(workspaceID: snapshot.workspaceID))
        }
    }

    func openTab(_ roomID: String) {
        guard let snapshot, roomID != snapshot.currentRoomID else { return }
        navigate(to: "/\(snapshot.workspaceID)/rooms/\(roomID)")
    }

    /// Returns the new project's id, or nil if it wasn't created — the sheet
    /// closes on success and files the optional company logo under that id.
    func createProject(name: String, color: String) async -> String? {
        let outcome = await call(
            "const f = window.__orionFrame; return f ? await f.createProject({ name, color }) : null;",
            arguments: ["name": name, "color": color]
        )
        guard outcome.succeeded else { return nil }
        // The page answers with the project's address: /<workspace>/projects/<id>.
        let parts = FrameDestination.pathComponents(outcome.path ?? "")
        guard parts.count > 2, parts[1] == "projects" else { return "" }
        return parts[2]
    }

    func rename(_ project: FrameProject, to name: String) async {
        await perform(
            "const f = window.__orionFrame; return f ? await f.renameProject(projectId, name) : null;",
            arguments: ["projectId": project.id, "name": name]
        )
    }

    func delete(_ project: FrameProject) async {
        await perform(
            "const f = window.__orionFrame; return f ? await f.deleteProject(projectId) : null;",
            arguments: ["projectId": project.id]
        )
    }

    func openArtifactPath(_ path: String) { navigate(to: path) }

    // MARK: Private

    private func navigate(to path: String) {
        // A project address is a server redirect to its first chat (creating
        // Main if needed). WKWebView can leave a client-side navigation to a
        // redirect blank, so load those as a full page.
        let leavingRoom = snapshot?.currentRoomID
        let destinationRoom = Self.roomID(in: path)
        let flushFirst = leavingRoom != nil && leavingRoom != destinationRoom
        if FrameDestination.pathComponents(path).dropFirst().first == "projects" {
            Task {
                if flushFirst { await flushBoard(of: leavingRoom) }
                commander?.load(path: path)
            }
            return
        }
        Task {
            // The save is debounced. Moving the page first makes that save look at the
            // new chat and the edit is refused, so write it while this chat is still open.
            if flushFirst { await flushBoard(of: leavingRoom) }
            let result = await commander?.callFrame(
                "const f = window.__orionFrame; return f ? f.navigate(path) : null;",
                arguments: ["path": path]
            )
            // No page to ask (it's mid-load or failed): load the address itself.
            if result == nil || result == .unavailable { commander?.load(path: path) }
        }
    }

    /// The chat id in a `/workspace/rooms/<id>` address, if this path is one.
    private static func roomID(in path: String) -> String? {
        let parts = FrameDestination.pathComponents(path)
        guard parts.count > 2, parts[1] == "rooms" else { return nil }
        return parts[2]
    }

    private func flushBoard(of roomID: String?) async {
        guard let roomID, let store = boardStores[roomID] else { return }
        await store.flushSave()
    }

    @discardableResult
    private func perform(_ body: String, arguments: [String: any Sendable]) async -> Bool {
        await call(body, arguments: arguments).succeeded
    }

    private func call(_ body: String, arguments: [String: any Sendable]) async -> (succeeded: Bool, path: String?) {
        guard let commander else { return (false, nil) }
        switch await commander.callFrame(body, arguments: arguments) {
        case .ok(let path):
            if let path { navigate(to: path) }
            return (true, path)
        case .failed(let message):
            errorMessage = message
        case .unavailable:
            errorMessage = String(localized: "Orion isn't ready yet. Wait for the page to load, then try again.")
        }
        return (false, nil)
    }
}

extension FrameModel: TodoSyncing {
    func saveTodo(_ item: FrameTodo) async -> Bool {
        let arguments: [String: any Sendable] = [
            "id": item.id, "text": item.text, "position": item.position,
            "projectId": item.projectID ?? NSNull(),
        ]
        return await perform(
            "const f = window.__orionFrame; return f ? await f.saveTodo({ id, text, projectId, position }) : null;",
            arguments: arguments
        )
    }

    func moveTodos(_ ids: [String], to stage: FrameTodoStage) async -> Bool {
        await perform(
            "const f = window.__orionFrame; return f ? await f.moveTodos(ids, stage) : null;",
            arguments: ["ids": ids, "stage": stage.rawValue]
        )
    }

    func deleteTodos(_ ids: [String]) async -> Bool {
        await perform(
            "const f = window.__orionFrame; return f ? await f.deleteTodos(ids) : null;",
            arguments: ["ids": ids]
        )
    }

    /// Tell the page which time zone the owner is in, for the 6 am to-dos.
    func reportTimeZone() async {
        guard let commander else { return }
        _ = await commander.callFrame(
            "const f = window.__orionFrame; return f && f.setTimeZone ? await f.setTimeZone(zone) : null;",
            arguments: ["zone": TimeZone.current.identifier]
        )
    }
}
