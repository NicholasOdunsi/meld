import Foundation
import OrionAppCore

@MainActor
enum WalyDesign {
    /// Built design screens the circles cover, in circle order. A circle can name several
    /// (an open flow map). The same screen circled twice is edited once.
    static func selectedScreens(circles: [WalyCircle], screens: [StreamScreen]) -> [StreamScreen] {
        var seen = Set<String>()
        var chosen: [StreamScreen] = []
        for circle in circles where circle.tool == .canvas {
            let ids = circle.screenIDs.isEmpty ? (circle.screenID.map { [$0] } ?? []) : circle.screenIDs
            for id in ids {
                guard seen.insert(id.lowercased()).inserted,
                      let screen = screens.first(where: {
                          $0.id.caseInsensitiveCompare(id) == .orderedSame && $0.state == .built
                      }) else { continue }
                chosen.append(screen)
            }
        }
        return chosen
    }

    /// The circle as the planner reads it. A circle on an element of an open screen knows that screen
    /// by id, though its words don't name it, so the name is added.
    static func circleWords(_ circle: WalyCircle, screens: [StreamScreen]) -> String {
        let words = circle.detail.map { "\(circle.tool.title) \($0)" } ?? circle.tool.title
        guard !words.contains("the screen \u{201C}"),
              let screen = selectedScreen(circles: [circle], screens: screens) else { return words }
        return "\(words); the screen \u{201C}\(screen.name)\u{201D}"
    }

    /// The one built design screen a circle landed on, or nil when it isn't exactly one.
    static func selectedScreen(circles: [WalyCircle], screens: [StreamScreen]) -> StreamScreen? {
        let found = selectedScreens(circles: circles, screens: screens)
        return found.count == 1 ? found[0] : nil
    }

    /// Doc words and screen-part words. Same lists as DOC_NOUN and BUILD_WORDS in
    /// packages/contracts/src/waly-request.ts; WalyRequestKindTests fails when they drift.
    static let docNoun = #"(?:docs?|documents?|prd|write-?up|spec)"#
    static let buildWords = #"(?:screens?|pages?|flows?|mockups?|prototypes?|onboarding|variations?|options?|links?|buttons?|header|footer|nav(?:bar|igation)?|menus?|fields?|forms?|cards?|sections?|modals?|banners?|icons?|logos?|tabs?)"#

    /// Only a clear "write a doc" request is a new document. Screen words later on
    /// ("a doc explaining the onboarding flow") don't change that; a doc word used as a
    /// screen part ("make the docs page") does. "update the document…" is an edit, and
    /// "design the onboarding flow based on the plan" is a flow that reads the doc.
    static func wantsDocument(_ request: String) -> Bool {
        let lowered = request.lowercased()
        let ask = lowered.range(
            of: #"\b(write|draft|create|make|give|start|prepare|put together)\s+(me\s+|us\s+)?(up\s+)?(a|an|the|my|our|this|that)?\s*(short|quick|brief|new|full|one-page|product|design)?\s*"# + docNoun + #"\b"#,
            options: .regularExpression) != nil
        let docAsScreen = lowered.range(
            of: #"\b"# + docNoun + #"\s+"# + buildWords + #"\b"#,
            options: .regularExpression) != nil
        return ask && !docAsScreen && !(hasSeveralParts(lowered) && mentionsScreens(lowered))
    }

    /// "write a doc, then design the screens" is a doc and screens, not just a doc.
    /// Same markers as hasSeveralParts in waly-request.ts.
    private static func hasSeveralParts(_ lowered: String) -> Bool {
        [" then ", ", then", " and then ", " after that", " also ", ";"].contains { lowered.contains($0) }
            || lowered.split(whereSeparator: { ".!?".contains($0) })
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count >= 2
    }

    /// Same words as SCREEN_RE, FLOW_RE and VARIATION_RE in waly-request.ts ("3 versions", "another version").
    private static func mentionsScreens(_ lowered: String) -> Bool {
        lowered.range(
            of: #"\b(screens?|pages?|mockups?|prototypes?|designs?|ui|flow|onboarding|journey|walkthrough|multi[- ]screen|options?|variations?|alternatives?|versions?)\b"#,
            options: .regularExpression) != nil
    }

    /// Words that point at the open doc: "based on these documents", "from the plan".
    private static let docWords = ["document", "documents", "doc", "docs", "plan", "brief", "spec", "notes", "based on"]

    /// A flow plan reads this much of the open doc; a screen brief keeps 4,000 characters.
    static let planDocLimit = 12_000

    private static func pointsAtDoc(_ request: String) -> Bool {
        let lowered = request.lowercased()
        return docWords.contains { word in
            lowered.range(of: "\\b\(word)\\b", options: .regularExpression) != nil
        }
    }

    /// The design request, with the open doc as the brief when the request points at it or Docs
    /// is where you were working. Fits the 4,000-character limit; the doc is what gets cut.
    static func brief(_ request: String, docTitle: String?, docText: String?, docsFocused: Bool) -> String {
        let limit = 4_000
        let ask = String(request.prefix(limit))
        guard pointsAtDoc(request) || docsFocused,
              let text = docText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return ask }
        let title = docTitle?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled"
        let header = "\n\nBuild the screens from this document, “\(title)”. Use its steps, names and content:\n"
        let room = limit - ask.count - header.count
        guard room > 200 else { return ask }
        return ask + header + String(text.prefix(room))
    }

    struct PlanDoc: Equatable {
        let title: String
        let text: String
    }

    /// One Docs draft in this project. `updatedAt` nil means the draft was saved before we recorded it.
    struct ProjectDoc: Equatable {
        var title: String
        var text: String
        var updatedAt: Date?

        init(title: String, text: String, updatedAt: Date? = nil) {
            self.title = title
            self.text = text
            self.updatedAt = updatedAt
        }
    }

    /// The doc a flow plan should follow, at most `planDocLimit` characters.
    /// The open doc wins when the request points at it or Docs is focused. Otherwise the project's
    /// most relevant draft: the title that shares the most words with the request, or, when none match,
    /// the most recently updated (later in the list when nothing has a time).
    static func planDoc(_ request: String, docTitle: String?, docText: String?, docsFocused: Bool,
                        projectDocs: [ProjectDoc] = []) -> PlanDoc? {
        if pointsAtDoc(request) || docsFocused,
           let text = docText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return clipped(title: docTitle ?? "", text: text)
        }
        return relevantProjectDoc(request, projectDocs)
    }

    private static let titleStopWords: Set<String> = [
        "this", "that", "with", "from", "your", "have", "they", "them", "what", "when",
        "where", "which", "about", "into", "over", "than", "then", "just", "only", "also",
        "been", "were", "will", "would", "could", "should", "there", "their", "make", "want",
        "need", "please", "doing", "users", "know", "meant",
    ]

    private static func significantWords(_ text: String) -> Set<String> {
        var words = Set<String>()
        var current = ""
        func consider() {
            if current.count >= 4, !titleStopWords.contains(current) { words.insert(current) }
            current = ""
        }
        for character in text.lowercased() {
            if character.isLetter { current.append(character) } else { consider() }
        }
        consider()
        return words
    }

    private static func clipped(title: String, text: String) -> PlanDoc {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled"
        return PlanDoc(title: String(name.prefix(200)), text: String(text.prefix(planDocLimit)))
    }

    private static func relevantProjectDoc(_ request: String, _ docs: [ProjectDoc]) -> PlanDoc? {
        let candidates: [(index: Int, doc: ProjectDoc)] = docs.enumerated().compactMap { index, doc in
            let text = doc.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return (index, ProjectDoc(title: doc.title, text: text, updatedAt: doc.updatedAt))
        }
        guard !candidates.isEmpty else { return nil }
        let requestWords = significantWords(request)
        let scored = candidates.map { item -> (index: Int, doc: ProjectDoc, score: Int) in
            (item.index, item.doc, significantWords(item.doc.title).intersection(requestWords).count)
        }
        let bestScore = scored.map(\.score).max() ?? 0
        let pool = bestScore > 0 ? scored.filter { $0.score == bestScore } : scored
        guard let winner = pool.max(by: { lhs, rhs in
            let left = lhs.doc.updatedAt ?? .distantPast
            let right = rhs.doc.updatedAt ?? .distantPast
            if left != right { return left < right }
            return lhs.index < rhs.index
        }) else { return nil }
        return clipped(title: winner.doc.title, text: winner.doc.text)
    }

    /// The name spoken in the bubble and written on the Canvas screen.
    static func boardLabel(_ title: String?) -> String {
        let name = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return String((name.isEmpty ? "Board" : name).prefix(120))
    }

    static func boardMakingText(_ title: String?) -> String {
        "Making \(boardLabel(title))…"
    }

    static func boardAddedText(_ title: String?) -> String {
        "Added \(boardLabel(title)) to Canvas"
    }

    /// One wide board for the single-screen generator. The chooser's brief says what to show;
    /// this does not pick a board type. The open doc is included by the same rule as `brief`.
    static func boardInstruction(_ request: String, brief: String, docTitle: String?, docText: String?,
                                 docsFocused: Bool) -> String {
        let limit = 4_000
        let rule = "Make ONE wide board on a single desktop screen. Set screenKey to a slug that starts with board-. Do not build app screens, a user flow, or more than one screen."
        var text = rule
        func append(_ header: String, _ body: String) {
            let room = limit - text.count - header.count
            guard room > 0 else { return }
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            text += header + String(trimmed.prefix(room))
        }
        append("\n\nWhat the board should show:\n", brief)
        append("\n\nThe owner said:\n", request)
        guard pointsAtDoc(request) || docsFocused,
              let body = docText?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty else {
            return String(text.prefix(limit))
        }
        let title = docTitle?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled"
        let header = "\n\nBase the board on this document, “\(String(title.prefix(200)))”. Use its names and content:\n"
        let room = limit - text.count - header.count
        guard room > 200 else { return String(text.prefix(limit)) }
        return text + header + String(body.prefix(room))
    }

    static func planningText(_ title: String?) -> String {
        "Planning \(title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "your flow")…"
    }

    static func designingText(ready: Int, total: Int) -> String {
        "Designing \(total) \(total == 1 ? "screen" : "screens")… (\(ready) of \(total) ready)"
    }

    static func addedText(name: String, built: Int, total: Int) -> String {
        built < total ? "Added \(name) to Canvas (\(built) of \(total) built)" : "Added \(name) to Canvas"
    }

    /// Each circled screen is updated in place, one after another, with the same instruction.
    /// One screen says "Updating Settings…". Several say "Updating 2 screens…".
    static func editScreens(_ instruction: String, screens: [StreamScreen], circles: [WalyCircle] = [], roomID: String,
                            frame: FrameModel, model: WorkspaceModel, waly: WalyController, session: Int,
                            poll: Duration = .seconds(2)) async {
        guard !screens.isEmpty else { return }
        let progress = screens.count > 1 ? "Updating \(screens.count) screens…" : nil
        for screen in screens {
            guard !waly.isStopped(session), !Task.isCancelled else { return }
            await generate(instruction, title: nil, screen: screen, roomID: roomID, frame: frame,
                           model: model, waly: waly, session: session, banner: progress, poll: poll, circles: circles)
            if waly.isStopped(session) { return }
            if waly.isCurrent(session), waly.state == .needsYou { return }
        }
    }

    /// One new screen. Not a flow, not a board, and not an overwrite of an existing screen.
    static func createScreen(_ instruction: String, title: String?, roomID: String,
                             frame: FrameModel, model: WorkspaceModel, waly: WalyController, session: Int,
                             poll: Duration = .seconds(2), reports: Bool = true) async {
        func wanted() -> Bool { !Task.isCancelled && !waly.isStopped(session) && frame.visibleStream?.roomID == roomID }
        func owns() -> Bool { waly.isCurrent(session) && !waly.isStopped(session) }
        func current() -> Bool { wanted() && owns() }
        defer { waly.endJob(session: session) }
        func fail(_ text: String) {
            waly.noteJobFailure(session: session, text)
            guard reports, current() else { return }
            waly.say(.init(text: text, style: .bubble))
            waly.showFailure()
        }

        guard wanted() else { return }
        model.dismissWalyActions()
        guard model.panes.tools.contains(.canvas) || model.panes.tools.count < PaneLayout.maxPanes else {
            fail("Close a pane to make room for Canvas.")
            return
        }
        let name = title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Screen"
        let action = "Designing \(name)…"
        let started = ContinuousClock.now
        func progress() -> String { WalyProgress.text(action, elapsed: .now - started, typical: "3–6 minutes") }
        if !waly.jobs.running.contains(where: { $0.session == session }) {
            waly.beginJob(session: session, title: name, tool: "create_screen", targets: [], progress: progress())
        }
        if owns() { waly.apply(.working) }
        waly.noteJobProgress(session: session, progress(), speak: true)
        let start = await frame.startWalyDesign(roomID: roomID, instruction: String(instruction.prefix(4_000)),
                                               name: name, screenID: nil, requestType: "create_screen")
        guard wanted() else { return }
        guard case .queued(let taskID) = start else {
            if case .failed(let message) = start { fail(message) }
            else { fail("The design couldn’t be started. Try again.") }
            return
        }

        let deadline = ContinuousClock.now + .seconds(600)
        while wanted(), ContinuousClock.now < deadline {
            let status = await frame.walyDesignStatus(roomID: roomID, taskID: taskID)
            guard wanted() else { return }
            switch status {
            case .ready(let screenID, let promoted, let versionID):
                if owns() { waly.target = .screen(id: screenID, circle: nil) }
                guard promoted else {
                    fail("I saved a version, but another update took priority. You can find it in the screen’s version history.")
                    return
                }
                let resolved: String?
                if let versionID {
                    resolved = versionID
                } else {
                    resolved = await frame.designVersions(roomID: roomID)[screenID.lowercased()]
                }
                if let resolved {
                    frame.notePromotedDesign(screenID: screenID, versionID: resolved, roomID: roomID, reveal: false)
                }
                let pill = "Added \(name) to Canvas"
                guard owns() else {
                    if reports, !waly.state.isListening, waly.state != .working { waly.say(.pill(pill)) }
                    return
                }
                model.request(.canvas)
                guard model.panes.tools.contains(.canvas) else {
                    fail("Your design is saved. Close a pane to make room for Canvas.")
                    return
                }
                if let resolved {
                    frame.notePromotedDesign(screenID: screenID, versionID: resolved, roomID: roomID, reveal: true)
                } else {
                    frame.focusWorkspaceScreen(screenID, roomID: roomID)
                }
                if reports {
                    waly.say(.pill(pill))
                    waly.apply(.done)
                }
                return
            case .failed(let message):
                fail(message)
                return
            case .queued, .pending:
                try? await Task.sleep(for: poll)
                waly.noteJobProgress(session: session, progress(), speak: false)
            }
        }
        fail("The design is taking longer than expected. Check Canvas for the result.")
    }

    /// N new screens next to `screen`. The source is left as it is.
    static func variations(_ instruction: String, count: Int, screen: StreamScreen, roomID: String,
                           frame: FrameModel, model: WorkspaceModel, waly: WalyController, session: Int,
                           poll: Duration = .seconds(2), reports: Bool = true) async {
        func wanted() -> Bool { !Task.isCancelled && !waly.isStopped(session) && frame.visibleStream?.roomID == roomID }
        func owns() -> Bool { waly.isCurrent(session) && !waly.isStopped(session) }
        func current() -> Bool { wanted() && owns() }
        defer { waly.endJob(session: session) }
        func fail(_ text: String) {
            waly.noteJobFailure(session: session, text)
            guard reports, current() else { return }
            waly.say(.init(text: text, style: .bubble))
            waly.showFailure()
        }
        guard wanted() else { return }
        model.dismissWalyActions()
        if owns() { waly.target = .screen(id: screen.id, circle: nil) }
        let start = await frame.startWalyDesign(
            roomID: roomID, instruction: String(instruction.prefix(4_000)),
            name: nil, screenID: screen.id, requestType: "variations", variationCount: count)
        guard wanted() else { return }
        guard case .queued(let taskID) = start else {
            if case .failed(let message) = start { fail(message) }
            else { fail("The design couldn’t be started. Try again.") }
            return
        }
        let deadline = ContinuousClock.now + .seconds(600)
        while wanted(), ContinuousClock.now < deadline {
            let status = await frame.walyDesignStatus(roomID: roomID, taskID: taskID)
            guard wanted() else { return }
            switch status {
            case .ready(let screenID, _, _):
                if reports, owns() {
                    waly.say(.pill("Added \(count) options next to \(screen.name)"))
                    waly.apply(.done)
                    frame.focusWorkspaceScreen(screenID, roomID: roomID)
                }
                return
            case .failed(let message):
                fail(message)
                return
            case .queued, .pending:
                try? await Task.sleep(for: poll)
            }
        }
        fail("The design is taking longer than expected. Check Canvas for the result.")
    }

    /// Broad restyles rewrite the whole screen. Local changes stay scoped.
    static func isBroadRestyle(_ text: String) -> Bool {
        text.range(of: #"\b(redesign|restyle|re-?skin|make (?:it|this|the screen) (?:dark|light)(?:er)?|(?:dark|light) (?:mode|theme)|new look|full redesign)\b"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The words that decide how one screen changes. In a request with several steps those are this
    /// step's brief, so "make home dark and shorten the login title" restyles only Home. What the
    /// brief says to keep ("while preserving the dark theme") doesn't count.
    static func requestType(_ instruction: String, brief: String?, stepScoped: Bool) -> String {
        guard stepScoped, let brief else { return isBroadRestyle(instruction) ? "edit_full" : "edit_scoped" }
        let change = brief.range(of: #"\b(?:while|preserv|keep|match|consistent|maintain)"#,
                                 options: [.regularExpression, .caseInsensitive]).map { String(brief[..<$0.lowerBound]) } ?? brief
        return isBroadRestyle(change) ? "edit_full" : "edit_scoped"
    }

    /// Something new becomes a planned flow; a circled screen is updated in place.
    /// `banner` replaces "Updating <name>…" when several screens share one line.
    static func generate(_ instruction: String, title: String?, screen: StreamScreen?, roomID: String,
                         frame: FrameModel, model: WorkspaceModel, waly: WalyController, session: Int,
                         banner: String? = nil, poll: Duration = .seconds(2), reports: Bool = true,
                         brief: String? = nil, circles: [WalyCircle] = [], stepScoped: Bool = false) async {
        guard let screen else {
            await designFlow(instruction, title: title, roomID: roomID, frame: frame, model: model,
                             waly: waly, session: session, poll: poll, reports: reports)
            return
        }
        /// Still wanted: no esc, same project. Summoning Waly for something else doesn't stop it.
        func wanted() -> Bool { !Task.isCancelled && !waly.isStopped(session) && frame.visibleStream?.roomID == roomID }
        /// Waly's bubble still belongs to this job.
        func owns() -> Bool { waly.isCurrent(session) && !waly.isStopped(session) }
        func current() -> Bool { wanted() && owns() }
        defer { waly.endJob(session: session) }
        func fail(_ text: String) {
            waly.noteJobFailure(session: session, text)
            guard reports, current() else { return }
            waly.say(.init(text: text, style: .bubble))
            waly.showFailure()
        }

        guard wanted() else { return }
        model.dismissWalyActions()
        guard model.panes.tools.contains(.canvas) || model.panes.tools.count < PaneLayout.maxPanes else {
            fail("Close a pane to make room for Canvas.")
            return
        }
        if screen.updating {
            fail("That screen is already updating. Try again when it finishes.")
            return
        }
        let action = banner ?? "Updating \(screen.name)…"
        let started = ContinuousClock.now
        func progress() -> String { WalyProgress.text(action, elapsed: .now - started, typical: "3–6 minutes") }
        if !waly.jobs.running.contains(where: { $0.session == session }) {
            let name = screen.name.trimmingCharacters(in: .whitespacesAndNewlines)
            waly.beginJob(session: session, title: name.isEmpty ? "that screen" : name, tool: "edit_screen",
                          targets: [WalyJobTarget(kind: .screen, id: screen.id)], progress: progress())
        }
        if owns() { waly.apply(.working) }
        waly.noteJobProgress(session: session, progress(), speak: true)
        let selections = circles.compactMap { $0.selections[screen.id.lowercased()] }
        if owns() {
            let circle = circles.first { $0.selections[screen.id.lowercased()] != nil }
            waly.target = .screen(id: screen.id, circle: circle)
        }
        guard !selections.contains(where: { $0.elements.isEmpty && $0.jpeg == nil }) else {
            fail("I couldn't see that part of the screen. Try circling it again.")
            return
        }
        guard instruction.utf16.count <= 4000, selections.count <= 5 else {
            fail("Try a shorter request or fewer circles.")
            return
        }
        let type = requestType(instruction, brief: brief, stepScoped: stepScoped)
        // A full rewrite gets no separate brief, so one step of several sends its brief as the request.
        let wording = type == "edit_full" && stepScoped ? brief ?? instruction : instruction
        let start = await frame.startWalyDesign(roomID: roomID, instruction: wording,
                                               name: nil, screenID: screen.id, versionID: screen.versionID,
                                               brief: brief, circles: selections, stepScoped: stepScoped,
                                               requestType: type)
        guard wanted() else { return }
        guard case .queued(let taskID) = start else {
            if case .failed(let message) = start { fail(message) }
            else { fail("The design couldn’t be started. Try again.") }
            return
        }

        let deadline = ContinuousClock.now + .seconds(600)
        while wanted(), ContinuousClock.now < deadline {
            let status = await frame.walyDesignStatus(roomID: roomID, taskID: taskID)
            guard wanted() else { return }
            switch status {
            case .ready(let screenID, let promoted, let versionID):
                guard promoted else {
                    fail("I saved a version, but another update took priority. You can find it in the screen’s version history.")
                    return
                }
                let resolved: String?
                if let versionID {
                    resolved = versionID
                } else {
                    resolved = await frame.designVersions(roomID: roomID)[screenID.lowercased()]
                }
                if let resolved {
                    frame.notePromotedDesign(screenID: screenID, versionID: resolved, roomID: roomID, reveal: false)
                }
                guard owns() else {
                    // You moved on to something else: the screen is on Canvas; don't pull you away.
                    if reports, !waly.state.isListening, waly.state != .working {
                        waly.say(.pill("Updated \(screen.name) on Canvas"))
                    }
                    return
                }
                model.request(.canvas)
                guard model.panes.tools.contains(.canvas) else {
                    fail("Your design is saved. Close a pane to make room for Canvas.")
                    return
                }
                if let resolved {
                    frame.notePromotedDesign(screenID: screenID, versionID: resolved, roomID: roomID, reveal: true)
                } else {
                    frame.focusWorkspaceScreen(screenID, roomID: roomID)
                }
                if reports {
                    waly.say(.pill("Updated \(screen.name) on Canvas"))
                    waly.apply(.done)
                }
                return
            case .failed(let message):
                fail(message)
                return
            case .queued, .pending:
                try? await Task.sleep(for: poll)
                waly.noteJobProgress(session: session, progress(), speak: false)
            }
        }
        fail("The design is taking longer than expected. Check Canvas for the result.")
    }

    /// Plan the flow (reading the project's plan doc), then build it: "Planning <name>…" →
    /// "Designing N screens… (k of N ready)" → "Added <name> to Canvas", then focus the flow card.
    /// Returns what was built, such as "Onboarding (3 of 5 built)", or nil when nothing was.
    @discardableResult
    static func designFlow(_ instruction: String, title: String?, roomID: String, frame: FrameModel,
                           model: WorkspaceModel, waly: WalyController, session: Int, poll: Duration,
                           reports: Bool = true) async -> String? {
        func wanted() -> Bool { !Task.isCancelled && !waly.isStopped(session) && frame.visibleStream?.roomID == roomID }
        func owns() -> Bool { waly.isCurrent(session) && !waly.isStopped(session) }
        func current() -> Bool { wanted() && owns() }
        defer { waly.endJob(session: session) }
        func fail(_ text: String) {
            waly.noteJobFailure(session: session, text)
            guard reports, current() else { return }
            waly.say(.init(text: text, style: .bubble))
            waly.showFailure()
        }

        guard wanted() else { return nil }
        model.dismissWalyActions()
        guard model.panes.tools.contains(.canvas) || model.panes.tools.count < PaneLayout.maxPanes else {
            fail("Close a pane to make room for Canvas.")
            return nil
        }
        var action = planningText(title)
        var typical = "1–2 minutes"
        let started = ContinuousClock.now
        func progress() -> String { WalyProgress.text(action, elapsed: .now - started, typical: typical) }
        if !waly.jobs.running.contains(where: { $0.session == session }) {
            let name = title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "your flow"
            waly.beginJob(session: session, title: name, tool: "design_flow", targets: [], progress: progress())
        }
        if owns() { waly.apply(.working) }
        waly.noteJobProgress(session: session, progress(), speak: true)
        let open = model.docs.current?.doc
        let projectDocs = model.docs.documents.entries.map { entry in
            ProjectDoc(title: entry.doc.title, text: entry.doc.body,
                       updatedAt: entry.updatedAt.map { Date(timeIntervalSince1970: TimeInterval($0)) })
        }
        let doc = planDoc(instruction, docTitle: open?.title, docText: open?.body,
                          docsFocused: model.focused == .docs && model.droppedFile == nil,
                          projectDocs: projectDocs)
        let start = await frame.startWalyDesignFlow(roomID: roomID, instruction: String(instruction.prefix(4_000)),
                                                    docTitle: doc?.title, docText: doc?.text)
        guard wanted() else { return nil }
        guard case .queued(let flowID, _) = start else {
            if case .failed(let message) = start { fail(message) }
            else { fail("The flow couldn’t be started. Try again.") }
            return nil
        }

        // Planning, then one or two build batches of up to 12 minutes each.
        let deadline = ContinuousClock.now + .seconds(1_200)
        while wanted(), ContinuousClock.now < deadline {
            let status = await frame.walyDesignFlowStatus(roomID: roomID, flowID: flowID)
            guard wanted() else { return nil }
            switch status {
            case .ready(_, let name, let screenIDs, let total):
                let label = name.isEmpty ? (title?.nilIfEmpty ?? "your flow") : name
                let pill = addedText(name: label, built: screenIDs.count, total: total)
                let made = screenIDs.count < total ? "\(label) (\(screenIDs.count) of \(total) built)" : label
                let versions = await frame.designVersions(roomID: roomID)
                for id in screenIDs {
                    if let version = versions[id.lowercased()] {
                        frame.notePromotedDesign(screenID: id, versionID: version, roomID: roomID, reveal: false)
                    }
                }
                guard owns() else {
                    // You moved on to something else: the flow is on Canvas; don't pull you away.
                    if reports, !waly.state.isListening, waly.state != .working { waly.say(.pill(pill)) }
                    return made
                }
                model.request(.canvas)
                guard model.panes.tools.contains(.canvas) else {
                    fail("Your flow is saved. Close a pane to make room for Canvas.")
                    return nil
                }
                // Part 1 fits the flow's card when the screen belongs to a flow.
                if let first = screenIDs.first {
                    if let version = versions[first.lowercased()] {
                        frame.notePromotedDesign(screenID: first, versionID: version, roomID: roomID, reveal: true)
                    } else {
                        frame.focusWorkspaceScreen(first, roomID: roomID)
                    }
                }
                if reports {
                    waly.say(.pill(pill))
                    waly.apply(.done)
                }
                return made
            case .failed(let message):
                fail(message)
                return nil
            case .building(_, let ready, let total):
                action = designingText(ready: ready, total: total)
                typical = "3–6 minutes"
            case .addingButton(_, _, _, let detail):
                action = detail
                typical = "1–2 minutes"
            case .queued, .planning:
                break
            }
            waly.noteJobProgress(session: session, progress(), speak: false)
            try? await Task.sleep(for: poll)
        }
        fail("The flow is taking longer than expected. Check Canvas for the result.")
        return nil
    }

    /// One wide board from the single-screen generator: the owner's words, the chooser's brief,
    /// and the open doc. Not a flow, and not app screens.
    static func board(_ request: String, title: String?, brief: String, roomID: String,
                      frame: FrameModel, model: WorkspaceModel, waly: WalyController, session: Int,
                      poll: Duration = .seconds(2), reports: Bool = true) async {
        func wanted() -> Bool { !Task.isCancelled && !waly.isStopped(session) && frame.visibleStream?.roomID == roomID }
        func owns() -> Bool { waly.isCurrent(session) && !waly.isStopped(session) }
        func current() -> Bool { wanted() && owns() }
        defer { waly.endJob(session: session) }
        func fail(_ text: String) {
            waly.noteJobFailure(session: session, text)
            guard reports, current() else { return }
            waly.say(.init(text: text, style: .bubble))
            waly.showFailure()
        }

        guard wanted() else { return }
        model.dismissWalyActions()
        guard model.panes.tools.contains(.canvas) || model.panes.tools.count < PaneLayout.maxPanes else {
            fail("Close a pane to make room for Canvas.")
            return
        }
        let action = boardMakingText(title)
        let started = ContinuousClock.now
        func progress() -> String { WalyProgress.text(action, elapsed: .now - started, typical: "3–6 minutes") }
        if !waly.jobs.running.contains(where: { $0.session == session }) {
            let name = title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "your board"
            waly.beginJob(session: session, title: name, tool: "make_board", targets: [], progress: progress())
        }
        if owns() { waly.apply(.working) }
        waly.noteJobProgress(session: session, progress(), speak: true)
        let open = model.docs.current?.doc
        let instruction = boardInstruction(request, brief: brief, docTitle: open?.title, docText: open?.body,
                                          docsFocused: model.focused == .docs && model.droppedFile == nil)
        let start = await frame.startWalyDesign(roomID: roomID, instruction: String(instruction.prefix(4_000)),
                                               name: boardLabel(title), screenID: nil, requestType: "create_screen")
        guard wanted() else { return }
        guard case .queued(let taskID) = start else {
            if case .failed(let message) = start { fail(message) }
            else { fail("The design couldn’t be started. Try again.") }
            return
        }

        let deadline = ContinuousClock.now + .seconds(600)
        while wanted(), ContinuousClock.now < deadline {
            let status = await frame.walyDesignStatus(roomID: roomID, taskID: taskID)
            guard wanted() else { return }
            switch status {
            case .ready(let screenID, let promoted, let versionID):
                guard promoted else {
                    fail("I saved a version, but another update took priority. You can find it in the screen’s version history.")
                    return
                }
                let resolved: String?
                if let versionID {
                    resolved = versionID
                } else {
                    resolved = await frame.designVersions(roomID: roomID)[screenID.lowercased()]
                }
                if let resolved {
                    frame.notePromotedDesign(screenID: screenID, versionID: resolved, roomID: roomID, reveal: false)
                }
                let pill = boardAddedText(title)
                guard owns() else {
                    if reports, !waly.state.isListening, waly.state != .working { waly.say(.pill(pill)) }
                    return
                }
                model.request(.canvas)
                guard model.panes.tools.contains(.canvas) else {
                    fail("Your board is saved. Close a pane to make room for Canvas.")
                    return
                }
                if let resolved {
                    frame.notePromotedDesign(screenID: screenID, versionID: resolved, roomID: roomID, reveal: true)
                } else {
                    frame.focusWorkspaceScreen(screenID, roomID: roomID)
                }
                if reports {
                    waly.say(.pill(pill))
                    waly.apply(.done)
                }
                return
            case .failed(let message):
                fail(message)
                return
            case .queued, .pending:
                try? await Task.sleep(for: poll)
                waly.noteJobProgress(session: session, progress(), speak: false)
            }
        }
        fail("The board is taking longer than expected. Check Canvas for the result.")
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
