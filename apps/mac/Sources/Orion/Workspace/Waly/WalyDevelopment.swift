import Foundation
import OrionAppCore

/// Prepares a Build worktree, then runs that worktree's dev server inside the workspace.
@MainActor
enum WalyDevelopment {
    static let preparationPrompt = """
    Inspect this linked repository and prepare its web app for Orion's local development preview.
    Identify the web app and its package manager, install the dependencies in this Build worktree,
    and verify the development server can start. Stop any server you start for verification so
    Orion can launch its own preview. Keep the site's source unchanged. Report any required
    environment variables or other setup you could not complete.
    """

    /// What the setup Build is for: run the site, read the code and explain it, show the site on
    /// Canvas, or read the code and map its pages into flows (`SiteFlowMapper`, in the background).
    enum Purpose { case run, explain, canvas, mapFlows }

    static let explanationPrompt = """
    Read this linked repository and explain it to someone who is not a developer. Start directly with
    the answer, with no introduction. In plain English and under 80 words, say what the project is,
    what it is built with, and whether it has a website that can be run on this Mac. Only read files:
    do not change anything, install anything or run the project.
    """

    /// Reads the linked repo and answers with its pages grouped into flows (spec 3a).
    /// `SiteFlowPlan.parse` reads the reply. The text must not change between runs:
    /// `preparationStar` finds an earlier map Build by this exact message.
    static let mapFlowsPrompt = """
    Read this linked repository's web app and map its pages for Orion's Canvas. Only read files: \
    do not change anything, install anything or run the project.
    Find every page a person can open (for example app/**/page.tsx, pages/**, or the router setup) \
    and the links and buttons that move between them. Group the pages into at most 4 flows a person \
    would follow, such as "Shopping" or "Account", with at most 12 pages each. In each flow, list the \
    main path first, in the order a person goes through it; the first page is where the flow starts. \
    Pages off the main path, such as errors or "Forgot password", are side pages: give each one a \
    "from" that is the route of the page it is reached from.
    Reply with JSON only, no other text, in exactly this shape:
    {"flows":[{"name":"Shopping","pages":[{"route":"/products/[id]","samplePath":"/products/gooseneck-kettle",\
    "name":"Product","role":"main","from":null}],"links":[{"from":"/","to":"/products/[id]","label":"View product"}]}]}
    "route" is the route as written in the code, with [param] for dynamic parts. "samplePath" is a real \
    path that opens the page: fill every [param] with a real value from the code or its data, or repeat \
    the route when it has no parameters. "role" is "main" or "side"; main pages have "from": null. \
    Every link's "from" and "to" are routes in the same flow, and "label" is the link or button text, \
    under 80 characters.
    """

    private static func prompt(for purpose: Purpose) -> String {
        switch purpose {
        case .explain: explanationPrompt
        case .mapFlows: mapFlowsPrompt
        case .run, .canvas: preparationPrompt
        }
    }

    /// How long setup waits for the Build to finish or the connected Mac to apply an approval.
    static var settleTimeout: Duration = .seconds(240)

    static func editPrompt(_ transcript: String, preview: WorkspaceModel.DevelopmentPreview?, circles: [WalyCircle]) -> String? {
        if let explicit = WalyIntent.websiteEditPrompt(transcript) { return explicit }
        // The project's site is on screen, so "make the button blue" is an edit even if no circle was captured.
        guard preview != nil, WalyIntent.editsSelection(transcript) else { return nil }
        return transcript
    }

    /// Browser is showing a local site for a project whose setup Build finished, but this app session
    /// didn't start it (the app was restarted, or the server was already running). Treat it as the preview.
    static func adoptRunningSite(frame: FrameModel, model: WorkspaceModel) {
        guard model.developmentPreview == nil, model.panes.tools.contains(.browser),
              let page = model.browserPageURL, let host = page.host(), ["127.0.0.1", "localhost"].contains(host),
              let stream = frame.visibleStream,
              let star = preparationStar(in: stream, prompt: preparationPrompt), star.status == .done,
              var parts = URLComponents(url: page, resolvingAgainstBaseURL: false) else { return }
        parts.path = "/"
        parts.query = nil
        parts.fragment = nil
        guard let url = parts.url else { return }
        model.adoptDevelopmentPreview(WorkspaceModel.DevelopmentPreview(starID: star.id, roomID: stream.roomID, url: url))
    }

    static func showSiteOnCanvas(frame: FrameModel, model: WorkspaceModel, waly: WalyController,
                                 session: Int, checkLoadedSite: ((URL) async -> Bool)? = nil,
                                 reports: Bool = true) async {
        model.dismissWalyActions()
        guard let stream = frame.visibleStream else {
            waly.sayOwned(.init(text: "Wait for this project to load, then try again.", style: .bubble), session: session)
            if waly.ownsFigure(session) { waly.showFailure() }
            return
        }
        guard model.panes.tools.contains(.canvas) || model.panes.tools.count < PaneLayout.maxPanes else {
            waly.sayOwned(.init(text: "Close a pane to make room for Canvas.", style: .bubble), session: session)
            if waly.ownsFigure(session) { waly.showFailure() }
            return
        }
        adoptRunningSite(frame: frame, model: model)
        let running = stream.stars.compactMap { star -> WorkspaceModel.DevelopmentPreview? in
            guard let url = frame.buildPreview.runningURL(for: star.id) else { return nil }
            return .init(starID: star.id, roomID: stream.roomID, url: url)
        }.first
        var preview = running
        if let browser = model.activeDevelopmentPreview(roomID: stream.roomID),
           let page = model.loadedBrowserPageURL, browser.serves(page) {
            if frame.buildPreview.runningURL(for: browser.starID) == browser.url {
                preview = browser
            } else {
                let responds = checkLoadedSite ?? frame.buildPreview.responds
                if await responds(page) { preview = browser }
            }
        }
        guard !waly.isStopped(session), !Task.isCancelled, frame.visibleStream?.roomID == stream.roomID else { return }
        if let preview,
           frame.showBuildInCanvas(preview.starID, roomID: preview.roomID, liveURL: preview.url) {
            if reports {
                waly.finishRequest(session: session, result: WalyResultMessage(text: "Site open on Canvas", focus: .canvas),
                                   allowDone: waly.ownsFigure(session))
            }
        } else if waly.ownsFigure(session) {
            model.setupPurpose = .canvas
            model.developmentSetup = .siteNotRunning
            waly.apply(.needsYou)
        } else {
            waly.sayOwned(.init(text: "Your site isn’t running yet.", style: .bubble), session: session)
        }
    }

    static func open(frame: FrameModel, model: WorkspaceModel, waly: WalyController, session: Int,
                     purpose: Purpose = .run, startPreview: (String) async -> URL?) async {
        func explain(_ message: String) {
            guard waly.isCurrent(session) else { return }
            model.developmentSetup = .failed(message)
            waly.apply(.needsYou)
        }
        guard let stream = frame.visibleStream else {
            explain("Wait for this project to load, then ask me to start the dev server again.")
            return
        }
        let room = stream.roomID
        let repository = model.githubRepository
        guard repository != nil || stream.buildCodeName != nil else {
            explain("Paste a GitHub repository link in this workspace, then ask me to start the dev server.")
            return
        }
        let destination: WorkspaceTool = purpose == .canvas ? .canvas : .browser
        guard model.panes.tools.contains(destination) || model.panes.tools.count < PaneLayout.maxPanes else {
            explain("Close a pane to make room for \(destination.title), then try again.")
            return
        }
        let setupID = UUID()
        model.developmentSetupID = setupID
        model.setupPurpose = purpose
        model.setupRoomID = room
        defer {
            if model.developmentSetupID == setupID {
                model.developmentSetupID = nil
                if model.developmentSetup?.isRunning == true {
                    model.developmentSetup = repository == nil ? nil : .ready
                }
            }
        }
        func current() -> Bool {
            waly.isCurrent(session) && !Task.isCancelled && frame.visibleStream?.roomID == room
                && model.developmentSetupID == setupID
        }
        waly.apply(.working)
        var linked = stream.buildCodeName
        if linked == nil, let repository {
            model.developmentSetup = .linking
            guard await frame.linkGitHubBuildCode(repository, create: false, provider: nil,
                                                 deviceID: frame.localBuildDeviceID) else {
                guard current() else { return }
                let message = frame.errorMessage ?? "I couldn't link that repository."
                frame.errorMessage = nil
                explain(message)
                return
            }
            linked = await wait(for: .seconds(90), while: current) { frame.visibleStream?.buildCodeName }
            guard current() else { return }
            guard linked != nil else {
                explain("The repo hasn’t finished linking. Check that the connected Mac is online and has access to the repo, then try again.")
                return
            }
        }
        guard current() else { return }
        if let repository, linked?.caseInsensitiveCompare(repository) != .orderedSame {
            explain("This project is linked to \(linked ?? "another repository"). Open the project for \(repository) or use a new project.")
            return
        }
        model.developmentSetup = .preparing(nil)
        let setupPrompt = prompt(for: purpose)
        let existing = frame.visibleStream.flatMap { preparationStar(in: $0, prompt: setupPrompt) }
        let starID: String
        if let existing, existing.status != .stuck {
            starID = existing.id
        } else {
            let known = Set(frame.visibleStream?.messages.map(\.id) ?? [])
            let sent = await frame.sendStream(setupPrompt, provider: nil, model: nil, build: true)
            guard current() else { return }
            guard sent else {
                let message = frame.errorMessage ?? "I couldn't start a Build on the connected Mac."
                frame.errorMessage = nil
                explain(message)
                return
            }
            let star = await wait(for: .seconds(45), while: current) {
                frame.visibleStream.flatMap { preparationStar(in: $0, prompt: setupPrompt, excluding: known) }
            }
            guard current() else { return }
            guard let star else {
                explain("The setup request was sent, but its Build status hasn’t arrived yet.")
                return
            }
            starID = star.id
        }
        model.setupStarID = starID
        let ready = await wait(for: settleTimeout, while: current) { () -> StreamStar? in
            guard let star = frame.visibleStream?.stars.first(where: { $0.id == starID }) else { return nil }
            if star.status == .working {
                model.developmentSetup = .preparing(star.build?.step)
                return nil
            }
            if let approval = star.build?.approval, approval.id != model.sentApprovalID,
               WalyApproval.read(approval.summary).isSafeToAutoApprove
                || (model.approveAllStarID == starID && !WalyApproval.read(approval.summary).isRisky) {
                // Only looks at files, or the user chose "Approve all" for this setup: answer it for them.
                model.sentApprovalID = approval.id
                model.developmentSetup = .preparing(purpose == .explain ? "Reading the code…"
                    : model.approveAllStarID == starID ? "Setting up the site…" : "Looking through the project’s files…")
                Task { @MainActor in
                    // If this fails the wait below times out and hands the decision back to the user.
                    if await !frame.answerBuildApproval(starID: starID, requestID: approval.id, approve: true) {
                        frame.errorMessage = nil
                    }
                }
                return nil
            }
            if let approval = star.build?.approval, approval.id == model.sentApprovalID {
                model.developmentSetup = .preparing("Waiting for the connected Mac to apply your decision.")
                return nil
            }
            return star
        }
        guard current() else { return }
        if ready == nil, let sent = model.sentApprovalID,
           let pending = frame.visibleStream?.stars.first(where: { $0.id == starID })?.build?.approval, pending.id == sent {
            // The decision never reached the Build. Offer Approve / Decline again instead of waiting forever.
            model.sentApprovalID = nil
            model.approvalError = "The connected Mac didn’t apply your decision. Try again."
            model.developmentSetup = .awaitingBuild
            waly.apply(.needsYou)
            return
        }
        if ready?.status == .needs_you || ready?.build?.approval != nil {
            model.developmentSetup = .awaitingBuild
            waly.apply(.needsYou)
            return
        }
        guard let ready, ready.status == .done, ready.build?.step != "Cancelled" else {
            let detail = ready?.build?.reply ?? ready?.build?.step
            explain(detail ?? "The site setup hasn’t finished. You can check its status again here.")
            return
        }
        if purpose == .explain {
            model.developmentSetup = .explained(
                WalyExplanation.text(from: ready.build?.reply) ?? "I read the repo, but I don’t have a summary to show. Try again.")
            waly.apply(.needsYou)
            return
        }
        guard model.panes.tools.contains(destination) || model.panes.tools.count < PaneLayout.maxPanes else {
            explain("Close a pane to make room for \(destination.title), then try again.")
            return
        }
        model.developmentSetup = .starting
        let url = await startPreview(starID)
        guard current() else { return }
        guard let url else {
            if let failure = frame.buildPreview.failure, failure.starID == starID {
                explain(failure.message)
            } else {
                explain("I couldn’t start the preview on this Mac.")
            }
            return
        }
        let preview = WorkspaceModel.DevelopmentPreview(starID: starID, roomID: room, url: url)
        if purpose == .canvas {
            guard frame.showBuildInCanvas(starID, roomID: room, liveURL: url) else {
                explain("Close a pane to make room for Canvas, then try again.")
                return
            }
            model.dismissWalyActions()
            waly.say(.pill("Site open on Canvas"))
            waly.apply(.done)
            return
        }
        model.developmentSetup = .loading
        model.showDevelopmentPreview(preview)
        let loaded = await wait(for: .seconds(30), while: current) { () -> Bool? in
            if let page = model.loadedBrowserPageURL { return preview.serves(page) }
            if model.failedBrowserURL == url { return false }
            return nil
        }
        guard current() else { return }
        guard loaded == true else {
            explain("The server started, but Browser couldn’t load its local page. Check the preview URL and try again.")
            return
        }
        model.developmentSetup = nil
        model.dismissWalyActions()
        waly.say(.pill("Dev server open in Browser"))
        waly.apply(.done)
    }

    static func preparationStar(in stream: StreamSnapshot, prompt: String, excluding known: Set<String> = []) -> StreamStar? {
        let ids = Set(stream.messages.filter { !$0.isOrion && !known.contains($0.id) && $0.text == prompt }.map(\.id))
        return stream.stars.first { $0.build != nil && ids.contains($0.sourceMessageID) }
    }

    private static func wait<T>(for duration: Duration, while current: () -> Bool, read: () -> T?) async -> T? {
        let deadline = ContinuousClock.now + duration
        while current() && ContinuousClock.now < deadline {
            if let result = read() { return result }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return nil
    }
}
