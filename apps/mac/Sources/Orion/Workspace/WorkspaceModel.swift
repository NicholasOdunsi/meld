import Foundation
import Observation
import OrionAppCore

typealias WalyMessage = WalyReply

/// One project's workspace: open panes, which pane has keyboard focus, and what Waly is saying.
@MainActor @Observable
final class WorkspaceModel {
    struct DevelopmentPreview: Equatable {
        let starID: String
        let roomID: String
        let url: URL

        func serves(_ page: URL) -> Bool {
            page.scheme == url.scheme && page.host() == url.host() && page.port == url.port
        }
    }

    enum DevelopmentSetup: Equatable {
        case ready, siteNotRunning, linking, preparing(String?), awaitingBuild, starting, loading, explained(String), failed(String)

        var isRunning: Bool {
            switch self {
            case .ready, .siteNotRunning, .awaitingBuild, .explained, .failed: false
            default: true
            }
        }
    }

    struct BuildRequest {
        let roomID: String
        let knownMessages: Set<String>
        let body: String

        func star(in stream: StreamSnapshot?) -> StreamStar? {
            guard let stream, stream.roomID == roomID,
                  let message = stream.messages.first(where: {
                      !$0.isOrion && !knownMessages.contains($0.id) && $0.text == body
                  }) else { return nil }
            return stream.stars.first {
                $0.build != nil && ($0.sourceMessageID == message.id || $0.followupMessageIDs.contains(message.id))
            }
        }
    }

    let docs: WorkspaceDocsModel

    var acceptsDocumentShortcuts: Bool {
        panes.tools.contains(.docs) && (focused == .docs || (focused == nil && panes.tools.count == 1))
            && droppedFile == nil && droppedText == nil
    }

    init(projectID: String = "", docStore: WorkspaceDocStore = .standard) {
        self.docs = WorkspaceDocsModel(projectID: projectID, store: docStore)
    }

    var panes = WorkspacePanes()
    var focused: WorkspaceTool?
    private(set) var flashing: WorkspaceTool?
    var waly: WalyMessage?
    /// File or text currently previewed in Docs.
    var droppedFile: URL? {
        didSet {
            // A newer drop or leaving the preview supersedes any pending import.
            documentImport?.cancel()
            documentImport = nil
            documentImportMessage = nil
        }
    }
    private(set) var documentImport: Task<Void, Never>?
    private(set) var documentImportMessage: String?
    var droppedText: String?
    /// URL the Browser pane should show next.
    var browserURL: URL?
    var browserPageURL: URL?
    var loadedBrowserPageURL: URL?
    var failedBrowserURL: URL?
    private(set) var githubRepository: String?
    private(set) var stagedLink: URL?
    struct WalyQuestion {
        let message: String
        let button: String
        /// The other button. Questions that mean "do this, or just answer" keep "Just answer".
        let decline: String
        let accept: @MainActor (Int) async -> Void
        let answer: @MainActor (Int) async -> Void
        /// Answers beyond the first two.
        var others: [(title: String, choose: @MainActor (Int) async -> Void)] = []
        /// Set on the planner's own questions: typed or spoken words resume that request.
        /// Without it, only words that name a button count as an answer.
        var resume: (@MainActor (WalyTypedReply) async -> Void)?

        init(message: String, button: String, decline: String = "Just answer",
             accept: @escaping @MainActor (Int) async -> Void,
             answer: @escaping @MainActor (Int) async -> Void) {
            self.message = message
            self.button = button
            self.decline = decline
            self.accept = accept
            self.answer = answer
        }
    }
    var walyQuestion: WalyQuestion?
    /// An ask from a job that kept going while the owner was speaking. Shown once Waly is free.
    var pendingWalyQuestion: WalyQuestion?

    /// Moves a queued ask onto the bubble once Waly isn't listening or busy with another request.
    func presentPendingWalyQuestion(state: WalyState) {
        guard let pending = pendingWalyQuestion else { return }
        guard !state.isListening, state != .thinking, state != .working, state != .needsYou else { return }
        guard walyQuestion == nil else { return }
        walyQuestion = pending
        pendingWalyQuestion = nil
        if waly?.text == pending.message { waly = nil }
    }
    struct DocUndo {
        let previous: WorkspaceDocuments.Entry
        let applied: WorkspaceDocuments.Entry
    }
    private var lastDocUndo: DocUndo?
    var walyDocUndo: DocUndo? {
        get { lastDocUndo?.applied.id == docs.current?.id ? lastDocUndo : nil }
        set { lastDocUndo = newValue }
    }
    var developmentSetup: DevelopmentSetup?
    var developmentSetupID: UUID?
    var setupStarID: String?
    /// The setup Build the user chose "Approve all" for. Later approvals on it are answered for them, unless risky.
    var approveAllStarID: String?
    /// What the bubble's setup Build is for, so Approve and Try again resume the same thing.
    var setupPurpose: WalyDevelopment.Purpose = .run
    var setupRoomID: String?
    var websiteBuild: BuildRequest?
    var sentApprovalID: String?
    var approvalError: String?
    private(set) var developmentPreview: DevelopmentPreview?
    var browserReload = 0
    private(set) var browserNavigation = 0

    /// Browsing another site removes its connection to the build worktree.
    func activeDevelopmentPreview(roomID: String?) -> DevelopmentPreview? {
        guard panes.tools.contains(.browser), let preview = developmentPreview, let page = browserPageURL,
              preview.roomID == roomID, preview.serves(page)
        else { return nil }
        return preview
    }

    /// Remember a site Browser is already showing, without reloading the page.
    func adoptDevelopmentPreview(_ preview: DevelopmentPreview) { developmentPreview = preview }

    func showDevelopmentPreview(_ preview: DevelopmentPreview) {
        developmentPreview = preview
        failedBrowserURL = nil
        if browserPageURL != preview.url || loadedBrowserPageURL != preview.url {
            browserPageURL = nil
            loadedBrowserPageURL = nil
            if browserURL == preview.url { browserNavigation += 1 }
        }
        browserURL = preview.url
        if !panes.tools.contains(.browser) { request(.browser) }
    }

    func browse(_ url: URL?) {
        browserURL = url
    }

    @discardableResult
    func viewStagedLink() -> Bool {
        guard let stagedLink,
              panes.tools.contains(.browser) || panes.tools.count < PaneLayout.maxPanes else { return false }
        dismissWalyActions()
        if browserURL == stagedLink { browserNavigation += 1 }
        browse(stagedLink)
        if !panes.tools.contains(.browser) { request(.browser) }
        return true
    }

    func dismissWalyActions() {
        stagedLink = nil
        walyQuestion = nil
        // The capsule chat clears its buttons when `walyQuestion` goes away.
        walyDocUndo = nil
        developmentSetup = nil
        developmentSetupID = nil
        setupStarID = nil
        approveAllStarID = nil
        setupPurpose = .run
        setupRoomID = nil
        websiteBuild = nil
        approvalError = nil
    }
    /// Attachment IDs staged for Waly's next request (Part 2 sends them).
    var pendingAttachmentIDs: [String] = []
    /// Where each open pane sits (workspace coordinates) and how to take its picture.
    var paneRects: [WorkspaceTool: CGRect] = [:]
    var captures: [WorkspaceTool: WalyPaneCapture] = [:]

    func request(_ tool: WorkspaceTool) {
        switch panes.request(tool) {
        case .flash(let tool):
            flashing = tool
            Task { try? await Task.sleep(for: .milliseconds(700)); if flashing == tool { flashing = nil } }
        case .full, .open, .ignore:
            break
        }
    }

    func importFile(_ url: URL) {
        docs.afterFlush { [self] in beginImport(url) }
    }

    private func beginImport(_ url: URL) {
        droppedFile = url
        droppedText = nil
        guard let format = WorkspaceDocumentImport(url: url) else { return }
        documentImportMessage = format == .pdf ? "Extracting PDF text…" : "Opening document…"
        let originals = docs.originalsDirectory
        documentImport = Task { [weak self] in
            let draft = await format.importDraft(from: url, originals: originals)
            guard let self, !Task.isCancelled else { return }
            self.documentImport = nil
            guard self.docs.create(draft) else {
                self.documentImportMessage = "Couldn’t save an editable copy. The original file is unchanged."
                return
            }
            self.droppedFile = nil
        }
    }

    func receive(_ item: DroppedItem) {
        if item.tool == .docs {
            docs.afterFlush { [self] in applyDrop(item) }
        } else {
            applyDrop(item)
        }
    }

    private func applyDrop(_ item: DroppedItem) {
        switch item {
        case .file(let url):
            beginImport(url)
        case .githubRepo(let owner, let repo, let url):
            dismissWalyActions()
            githubRepository = "\(owner)/\(repo.hasSuffix(".git") ? String(repo.dropLast(4)) : repo)"
            stagedLink = url
            developmentSetup = .ready
            return
        case .webLink(let url):
            dismissWalyActions()
            githubRepository = nil
            stagedLink = url
            return
        case .text(let text):
            guard !text.isEmpty else { return }
            droppedFile = nil
            droppedText = docs.create(WorkspaceDoc(title: "", body: text)) ? nil : text
        }
        if !panes.tools.contains(item.tool) { request(item.tool) }
        if documentImport != nil || (droppedFile == nil && droppedText == nil) {
            // Local imports aren't staged for the next chat request.
            waly = nil
            focused = .docs
            return
        }
        waly = WalyMessage(text: "What do you want me to do with \(item.displayName)?", style: .bubble)
    }

    /// Waly's question about the last drop, handed over once (Waly shows it on the next summon).
    func takeWalyQuestion() -> WalyMessage? {
        defer { waly = nil }
        return waly
    }

    func close(_ tool: WorkspaceTool) {
        panes.close(tool)
        paneRects[tool] = nil
        captures[tool] = nil
        if focused == tool { focused = nil }
        if tool == .docs {
            droppedFile = nil
            droppedText = nil
        }
        if tool == .browser {
            browserPageURL = nil
            loadedBrowserPageURL = nil
        }
    }

    func clearFocus() { focused = nil }
}
