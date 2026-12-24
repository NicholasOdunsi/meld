import Foundation
import Observation
import OrionAppCore

/// One workspace's Waly: summon → listen → send → reply, with timers for the
/// states that end on their own and for pills that fade.
@MainActor @Observable
final class WalyController {
    private(set) var state: WalyState = .resting
    private(set) var reply: WalyReply? {
        didSet {
            if reply == nil {
                if resultIsShowing { failed = false }
                resultIsShowing = false
                resultFocus = .none
                resultHovering = false
            }
        }
    }
    /// The reply is the end-of-request result. It stays up longer, and a click opens what changed.
    private(set) var resultIsShowing = false
    private(set) var resultFocus: WalyResultFocus = .none
    var anchor: CGPoint = .zero
    var target: WalyTarget?
    var trackedTarget: WalyTarget? {
        [.thinking, .working, .needsYou, .done].contains(state) || resultIsShowing ? target : nil
    }

    private var failed = false
    private var planning = false

    var expression: Bloom.Expression {
        if state.isListening { return .init(state) }
        if failed { return .error }
        if planning { return .thinking }
        if resultIsShowing, state == .resting { return .done }
        return .init(state)
    }

    /// Requests for help and recoverable failures both keep the bubble open.
    func showFailure() {
        apply(.needsYou)
        failed = true
    }

    func endPlanning(session: Int) {
        if ownsFigure(session) { planning = false }
    }

    var pointer: CGPoint = .zero
    /// Hands over (and clears) the current project's question about a dropped file, shown on summon.
    /// Each project keeps its own on its `WorkspaceModel`, so a question never follows you to another project.
    @ObservationIgnored var takePendingQuestion: (@MainActor () -> WalyReply?)?
    /// Circles drawn while listening, in workspace coordinates.
    private(set) var strokes: [[CGPoint]] = []
    /// The trail was handed to a send and is fading out.
    private(set) var strokesFading = false
    /// Called with what was heard and the circles drawn while listening (workspace coordinates).
    @ObservationIgnored var onRunSiteOnCanvas: (@MainActor (Int) async -> Void)?
    @ObservationIgnored var onSend: (@MainActor (String, [[CGPoint]]) async -> Void)?
    /// A click on the result message. The workspace opens the screen, doc, or canvas it names.
    @ObservationIgnored var onOpenResult: (@MainActor (WalyResultFocus) -> Void)?
    /// Reads each reply aloud when set (the workspace wires it to `WalyVoice`).
    /// Never called while Waly is listening, so the microphone doesn't hear it.
    @ObservationIgnored var speaker: (@MainActor (String) -> Void)?
    /// Silences any reply being read aloud (called before the microphone opens and on cancel).
    @ObservationIgnored var stopSpeaking: (@MainActor () -> Void)?

    let listener: any WalyListening
    @ObservationIgnored private let cursor: @MainActor (Bool) -> Void
    @ObservationIgnored private var cursorShown = false
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var stateTimer: Task<Void, Never>?
    @ObservationIgnored private var replyTimer: Task<Void, Never>?
    @ObservationIgnored private var resultHovering = false
    @ObservationIgnored private var fadeTimer: Task<Void, Never>?
    /// Bumped by every summon and cancel; a start or stop from an older summon
    /// checks it and does nothing.
    @ObservationIgnored private(set) var session = 0
    /// Bumped by `cancel()` and `cancelAll()`. Long jobs do not watch this; each one stops only
    /// when its own session is marked stopped.
    @ObservationIgnored private(set) var cancels = 0
    /// Long builds. A new summon leaves them running; Esc stops only the focused one.
    var jobs = WalyJobs()
    /// Sessions whose job Esc, or leaving the project, has stopped.
    @ObservationIgnored private var stoppedSessions: Set<Int> = []
    /// Agent tasks that were summoned away from. Esc does not cancel these.
    @ObservationIgnored private var background: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var liveSessions: Set<Int> = []
    /// A long job that failed without owning the bubble. The agent reads it when the step returns.
    @ObservationIgnored private var jobFailures: [Int: String] = [:]
    /// The microphone may be on: `start()` was called and no `stop()` has finished yet.
    @ObservationIgnored private var micOpen = false
    /// One tracker per chat request. A later send must not drop an earlier answer.
    @ObservationIgnored private var trackers: [Int: WalyReplyTracker] = [:]
    /// The room each tracked request was sent in; a stream from any other room ends that tracker.
    @ObservationIgnored private var trackedRooms: [Int: String] = [:]
    /// Messages that belong to a tracked request: its own, and the answers it has shown.
    @ObservationIgnored private var takenMessages: Set<String> = []
    /// Titles of jobs paused for a question, so the item can come back when work resumes.
    @ObservationIgnored private var pausedJobs: [Int: (title: String, tool: String)] = [:]
    /// A question from a background job. The next summon shows it; it does not open over the mic.
    @ObservationIgnored private var queuedQuestion: WalyReply?
    /// The previous request finalising the microphone. A new listen waits for it.
    @ObservationIgnored private var micRelease: Task<String, Never>?

    static let pillLifetime: Duration = .seconds(4)

    init(listener: any WalyListening = WalyListener(),
         cursor: @escaping @MainActor (Bool) -> Void = { $0 ? WalyCursor.push() : WalyCursor.pop() }) {
        self.listener = listener
        self.cursor = cursor
        listener.whenMicrophoneLost { [weak self] in self?.microphoneLost() }
    }

    static let microphoneLostMessage = "The microphone changed and I can't hear it anymore. Tap ⌥ to send what I heard."

    /// The microphone went away mid-recording and could not be reopened. Waly keeps what it heard.
    private func microphoneLost() {
        guard micOpen, state.isListening else { return }
        say(WalyReply(text: Self.microphoneLostMessage, style: .bubble))
    }

    /// Listening has ended, so the prompt to tap ⌥ is no longer true. Drop it from the capsule and the chat.
    private func dismissLostMicrophonePrompt() {
        if reply?.text == Self.microphoneLostMessage { reply = nil }
        messages.removeAll { !$0.fromUser && $0.text == Self.microphoneLostMessage }
    }

    struct Message: Identifiable {
        let id = UUID()
        let text: String
        let fromUser: Bool
    }

    struct WalyAnswer {
        var title: String
        var choose: @MainActor () -> Void
    }

    struct WalyPrompt {
        var message: String
        var acceptTitle: String
        var declineTitle: String
        var accept: @MainActor () -> Void
        var decline: @MainActor () -> Void
        /// Answers beyond the first two.
        var others: [WalyAnswer] = []
        /// The question itself, for words typed or spoken instead of a click.
        var question: WorkspaceModel.WalyQuestion?

        var answers: [WalyAnswer] {
            [WalyAnswer(title: acceptTitle, choose: accept), WalyAnswer(title: declineTitle, choose: decline)] + others
        }
    }

    private(set) var messages: [Message] = []
    var draft = "" {
        didSet {
            // Deleting the draft drops the circles that belonged to it.
            if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                draftStrokes = []
                draftCircles = []
            }
        }
    }
    private(set) var draftStrokes: [[CGPoint]] = []
    /// Circles resolved when they were drawn, kept with the draft they belong to.
    private(set) var draftCircles: [WalyCapturedCircle] = []
    /// Circles resolved when they were drawn, keyed by stroke index so a slow first circle stays first.
    private var drawnByStroke: [Int: WalyCapturedCircle] = [:]
    var drawnCircles: [WalyCapturedCircle] {
        drawnByStroke.keys.sorted().compactMap { drawnByStroke[$0] }
    }
    private var resolving: [Task<Void, Never>] = []
    @ObservationIgnored var resolveStroke: (@MainActor ([CGPoint]) async -> WalyCapturedCircle?)?
    private(set) var chatOpen = false
    /// Bumped when the user opens the chat or clicks it. The panel takes the keyboard only then.
    private(set) var focusRequest = 0
    var listOpen = false
    /// A question Waly is waiting on. The capsule chat shows it; the workspace does not add a second Bloom.
    var prompt: WalyPrompt?
    /// Speech recognition is finishing. Stop is disabled and the capsule says Finishing…
    private(set) var finishing = false
    @ObservationIgnored private var finishSend = false
    @ObservationIgnored private var finishWaiters: [CheckedContinuation<Void, Never>] = []
    /// True while Orion is in the background. The microphone must not stay on then.
    private(set) var backgrounded = false
    @ObservationIgnored private var prepareClose: Task<Void, Never>?

    func note(_ text: String) {
        record(text)
    }

    /// The answer picked for a question, shown in the chat as the owner's own message.
    func noteAnswer(_ title: String) {
        record(title, fromUser: true)
    }

    private func record(_ text: String, fromUser: Bool = false) {
        messages.append(Message(text: text, fromUser: fromUser))
        if messages.count > 100 { messages.removeFirst() }
    }

    /// ⌘E.
    func toggleChat() async {
        if chatOpen { collapse() } else { await expandChat() }
    }

    func expandChat(focus: Bool = true) async {
        await keepListeningAsDraft()
        listOpen = false
        chatOpen = true
        if focus { focusRequest += 1 }
    }

    func clearPrompt() {
        prompt = nil
    }

    func requestChatFocus() {
        guard chatOpen else { return }
        focusRequest += 1
    }

    func requestListFocus() {
        guard listOpen else { return }
        focusRequest += 1
    }

    /// Planning failed and the request went to Orion's chat. Keep it on the list.
    func showChatWork(session: Int, request: String) {
        guard !jobs.running.contains(where: { $0.session == session }) else { return }
        _ = beginJob(session: session, title: WalyJobs.planningTitle(for: request),
                     tool: "chat", targets: [], progress: "Working…")
    }

    /// Stop keeps what was heard. Speech recognition finishes first, so the last words are not lost.
    /// A second Stop or Expand waits for the same finish. Send turns that finish into a send.
    func keepListeningAsDraft() async {
        if finishing {
            await waitForFinish()
            return
        }
        guard state.isListening else { return }
        await finishListening(send: false)
    }

    private func waitForFinish() async {
        await withCheckedContinuation { finishWaiters.append($0) }
    }

    private func finishListening(send: Bool) async {
        finishing = true
        finishSend = send
        let drawn = strokes.filter { $0.count > 1 }
        var circles: [WalyCapturedCircle] = []
        let text: String
        if state == .summoned || !micOpen {
            text = ""
            cancel()
        } else {
            let requestSession = session
            // Finalize through the existing stop path. Do not cancel, which throws the words away.
            // The microphone stops first; capturing a circle can take seconds.
            text = await listener.stop()
            guard session == requestSession else {
                endFinish()
                return
            }
            micOpen = false
            showCursor(false)
            // The words are in the draft now, and ⌥ would start a new recording.
            dismissLostMicrophonePrompt()
            await waitForCircles()
            guard session == requestSession else {
                endFinish()
                return
            }
            circles = drawnCircles
            clearStrokes()
            drawnByStroke = [:]
            if state.next(.cancel) != nil { apply(.cancel) }
        }
        let shouldSend = finishSend
        if shouldSend, !text.isEmpty {
            endFinish()
            submitHeard(text, strokes: drawn, circles: circles)
            return
        }
        if !text.isEmpty {
            draft = [draft, text].filter { !$0.isEmpty }.joined(separator: " ")
        }
        draftStrokes += drawn
        draftCircles += circles
        endFinish()
    }

    private func endFinish() {
        finishing = false
        finishSend = false
        let waiters = finishWaiters
        finishWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    private func submitHeard(_ text: String, strokes: [[CGPoint]], circles: [WalyCapturedCircle]) {
        beginSession()
        drawnByStroke = Dictionary(uniqueKeysWithValues: circles.enumerated().map { ($0.offset, $0.element) })
        apply(.tap)
        let requestSession = session
        work = Task { [weak self] in
            guard let self, !Task.isCancelled, self.isCurrent(requestSession) else { return }
            await self.submit(text, strokes: strokes, session: requestSession)
        }
    }

    func waitForCircles() async {
        let pending = resolving
        resolving = []
        for task in pending { await task.value }
    }

    @discardableResult
    func collapse() -> Bool {
        guard chatOpen || listOpen else { return false }
        chatOpen = false
        listOpen = false
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draftStrokes = []
            draftCircles = []
        }
        return true
    }

    func sendDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard chatOpen, !text.isEmpty, !state.isListening else { return }
        let circles = draftStrokes
        let captured = draftCircles
        draft = ""
        draftStrokes = []
        draftCircles = []
        beginSession()
        drawnByStroke = Dictionary(uniqueKeysWithValues: captured.enumerated().map { ($0.offset, $0.element) })
        apply(.tap)
        let requestSession = session
        work = Task { [weak self] in
            guard let self, !Task.isCancelled, self.isCurrent(requestSession) else { return }
            await self.submit(text, strokes: circles, session: requestSession)
        }
    }

    private func submit(_ text: String, strokes: [[CGPoint]], session: Int) async {
        record(text, fromUser: true)
        beginPlanning(session: session, request: text)
        await onSend?(text, strokes)
        endPlanningIfUnchanged(session: session)
    }

    /// ⌥ was tapped.
    func tap() {
        if listOpen { listOpen = false }
        if finishing {
            finishSend = true
            return
        }
        if state.isListening { send() } else if state.next(.tap) != nil { summon() }
    }

    /// Use the same tracked request lifecycle when the user starts setup from the bubble.
    func startDevelopment() { startSetup("Start the dev server") }

    /// Waly reads the repo and explains it in the bubble.
    func explainRepository() { startSetup("Explain this repo") }

    /// Resume whichever setup the bubble was doing (Approve, Try again, Check status).
    func resumeSetup(_ purpose: WalyDevelopment.Purpose) {
        switch purpose {
        case .run: startDevelopment()
        case .explain: explainRepository()
        case .canvas:
            guard let onRunSiteOnCanvas else { return }
            beginSetup(onRunSiteOnCanvas)
        case .mapFlows:
            // Mapping runs in the background (`SiteFlowMapper`) and never owns the bubble.
            break
        }
    }

    private func startSetup(_ request: String) {
        guard let onSend else { return }
        beginSetup { _ in await onSend(request, []) }
    }

    func beginSetup(_ operation: @escaping @MainActor (Int) async -> Void) {
        prompt = nil
        cancel()
        session += 1
        apply(.tap)
        apply(.tap)
        let requestSession = session
        work = Task { await operation(requestSession) }
    }

    /// True while nothing has summoned or cancelled Waly since `session` was read.
    func isCurrent(_ session: Int) -> Bool { self.session == session }

    /// This job still has the figure, and the owner is not speaking into the microphone.
    func ownsFigure(_ session: Int) -> Bool {
        isCurrent(session) && !isStopped(session) && !state.isListening
    }

    /// Esc or leaving the project stopped this request. A newer summon does not.
    func isStopped(_ session: Int) -> Bool { stoppedSessions.contains(session) }

    func noteRun(_ session: Int) { liveSessions.insert(session) }

    func endRun(_ session: Int) {
        liveSessions.remove(session)
        background[session] = nil
    }

    /// Starts a long job, or refreshes this session's chip when planning becomes a build.
    /// False when three other jobs are already running.
    @discardableResult
    func beginJob(session: Int, title: String, tool: String, targets: [WalyJobTarget], progress: String) -> Bool {
        jobs.start(session: session, title: title, tool: tool, targets: targets, progress: progress) != nil
    }

    /// The request has been sent and is choosing its steps. The chip says "Planning…".
    func beginPlanning(session: Int, request: String) {
        guard !isStopped(session) else { return }
        if ownsFigure(session) { planning = state == .working || state == .needsYou }
        _ = beginJob(session: session, title: WalyJobs.planningTitle(for: request), tool: "plan",
                     targets: [], progress: WalyJobs.planningProgress)
    }

    /// The request finished. The summary is a pill when the figure is free or the owner is speaking,
    /// and a chip when another request has the figure. The figure moves to done only for its own job.
    func finishRequest(session: Int, result: WalyResultMessage?, allowDone: Bool, failed: Bool = false) {
        guard !isStopped(session) else {
            endJob(session: session)
            return
        }
        let owns = isCurrent(session)
        let coversAnother = !owns && (state == .thinking || state == .working || state == .needsYou)
        if let result {
            if coversAnother {
                parkResult(session: session, text: result.text)
            } else {
                showResult(result, failed: failed)
                endJob(session: session)
            }
        } else {
            endJob(session: session)
        }
        if allowDone, owns, !state.isListening,
           state == .thinking || state == .working || state == .needsYou {
            apply(.done)
        }
    }

    /// A note from a job. It uses the figure only while that job owns it and the mic is closed.
    func sayOwned(_ reply: WalyReply, session: Int) {
        guard !isStopped(session) else { return }
        if ownsFigure(session) {
            say(reply)
            return
        }
        finishRequest(session: session, result: WalyResultMessage(text: reply.text, focus: .none), allowDone: false)
    }

    /// A figure transition from a job. Ignored while the owner is speaking or another request owns the figure.
    func applyOwned(_ event: WalyState.Event, session: Int) {
        guard ownsFigure(session) else { return }
        apply(event)
    }

    func endJob(session: Int) {
        _ = jobs.finish(session: session)
    }

    /// Remembered even when the bubble belongs to a newer request, so the step is not reported as a success.
    func noteJobFailure(session: Int, _ text: String) {
        jobFailures[session] = text
    }

    func takeJobFailure(session: Int) -> String? {
        jobFailures.removeValue(forKey: session)
    }

    /// The chip always updates. The bubble updates only while this request still owns it.
    func noteJobProgress(session: Int, _ text: String, speak: Bool) {
        jobs.setProgress(session: session, text)
        guard isCurrent(session), !isStopped(session) else { return }
        if speak {
            say(.init(text: text, style: .bubble))
        } else if state == .working {
            updateProgress(text)
        }
    }

    /// Waly sent a request and is following Orion's answer.
    var isAwaitingReply: Bool { !trackers.isEmpty }

    /// Call right after a successful send with the message IDs that existed before it.
    /// `job` is the request that sent it. Later replies stay with that job when the figure moves on.
    func track(knownMessageIDs: Set<String>, session job: Int? = nil) {
        let id = job ?? session
        trackers[id] = WalyReplyTracker(knownMessageIDs: knownMessageIDs)
        trackedRooms[id] = nil
    }

    /// Call whenever the visible stream changes.
    func observe(_ stream: StreamSnapshot?) {
        guard let stream else { return }
        // A request still waiting for its first answer gets first pick, then the older one.
        let order = trackers.sorted {
            ($0.value.answered ? 1 : 0, $0.key) < ($1.value.answered ? 1 : 0, $1.key)
        }
        for job in order.map(\.key) {
            observe(stream, job: job)
        }
    }

    private func observe(_ stream: StreamSnapshot, job: Int) {
        guard var tracker = trackers[job] else { return }
        if let room = trackedRooms[job], room != stream.roomID {
            endJob(session: job)
            stopTracking(job)
            return
        }
        trackedRooms[job] = stream.roomID
        let events = tracker.update(messages: stream.messages, stars: stream.stars, busy: stream.orionBusy,
                                    taken: takenMessages)
        trackers[job] = tracker
        takenMessages.formUnion(tracker.claimed)
        var said: WalyReply?
        var terminal = false
        let owns = ownsFigure(job)
        for event in events {
            switch event {
            case .say(let reply):
                said = reply
                if owns { say(reply) }
            case .state(let event):
                if owns { apply(event) }
                if event == .done || event == .stuck { terminal = true }
                // A question hands the request back to the owner. The job is no longer running.
                if event == .needsYou { pauseJob(session: job) }
                if event == .working { resumeJob(session: job) }
            }
        }
        if !owns {
            landTracked(said, session: job, terminal: terminal)
        } else if terminal {
            // The reply was already shown. The job itself still has to leave the running list.
            endJob(session: job)
        }
        if terminal { stopTracking(job) }
    }

    private func pauseJob(session: Int) {
        if let job = jobs.running.first(where: { $0.session == session }) {
            pausedJobs[session] = (job.title, job.tool)
        }
        endJob(session: session)
    }

    private func resumeJob(session: Int) {
        guard !jobs.running.contains(where: { $0.session == session }) else { return }
        let paused = pausedJobs.removeValue(forKey: session)
        _ = beginJob(session: session, title: paused?.title ?? "Working", tool: paused?.tool ?? "chat",
                     targets: [], progress: "Working…")
    }

    /// A reply for a job that no longer owns the figure. A finished pill still appears; a question waits.
    private func landTracked(_ reply: WalyReply?, session job: Int, terminal: Bool) {
        guard !isStopped(job) else { return }
        if let reply, reply.style == .bubble {
            queuedQuestion = reply
            if !terminal, jobs.running.contains(where: { $0.session == job }) {
                jobs.setProgress(session: job, reply.text)
            }
            if !terminal { return }
        }
        if terminal {
            if let reply {
                finishRequest(session: job, result: WalyResultMessage(text: reply.text, focus: .none), allowDone: false)
            } else {
                endJob(session: job) // Its answer is already in the chat.
            }
            return
        }
        if let reply {
            record(reply.text) // In the chat now, listed or not; a later request's answer follows it.
            jobs.setProgress(session: job, reply.text)
        }
    }

    private func stopTracking(_ job: Int? = nil) {
        if let job {
            trackers[job] = nil
            trackedRooms[job] = nil
            pausedJobs[job] = nil
        } else {
            trackers.removeAll()
            trackedRooms.removeAll()
            takenMessages.removeAll()
            pausedJobs.removeAll()
        }
    }

    /// esc: stop listening, or dismiss what Waly is showing.
    /// Also used when the workspace goes away, so it tears down the microphone
    /// and the cursor even when the state machine has nothing to cancel.
    /// Esc while a job has the bubble cancels that job. A job already moved to the chip keeps going.
    /// Esc while listening only stops listening: a question that was showing stays.
    func cancel() {
        if !state.isListening { prompt = nil }
        prepareClose?.cancel()
        prepareClose = nil
        let ending = session
        if trackers[ending] != nil { stopTracking(ending) }
        stopSpeaking?()
        clearStrokes()
        let cancellable = state.next(.cancel) != nil
        guard cancellable || cursorShown || micOpen || reply != nil || finishing else { return }
        stopSession(session)
        session += 1
        cancels += 1
        work?.cancel()
        work = nil
        if micOpen {
            listener.cancel()
            micOpen = false
        }
        showCursor(false)
        replyTimer?.cancel()
        reply = nil
        target = nil
        failed = false
        if cancellable { apply(.cancel) }
    }

    /// Leaving the project or the workspace stops every job, including ones on the chip.
    func cancelAll() {
        messages = []
        draft = ""
        draftStrokes = []
        draftCircles = []
        drawnByStroke = [:]
        prompt = nil
        stopAllWork()
    }

    func stopAllWork() {
        collapse()
        stopTracking()
        for id in liveSessions { stoppedSessions.insert(id) }
        for id in background.keys { stoppedSessions.insert(id) }
        stoppedSessions.insert(session)
        let tasks = Array(background.values)
        background.removeAll()
        jobs.cancelAll()
        for task in tasks { task.cancel() }
        work?.cancel()
        cancel()
    }

    private func stopSession(_ session: Int) {
        stoppedSessions.insert(session)
        _ = jobs.cancel(session: session)
        background[session]?.cancel()
        background[session] = nil
    }

    func beginStroke(at point: CGPoint) {
        guard state == .summoned || state == .listening || state == .pointing else { return }
        if strokesFading { clearStrokes() }
        strokes.append([point])
        apply(.dragBegan)
    }

    func extendStroke(to point: CGPoint) {
        guard state == .pointing, !strokes.isEmpty else { return }
        strokes[strokes.count - 1].append(point)
    }

    func endStroke() {
        guard state == .pointing else { return }
        if let last = strokes.last, last.count < 2 { strokes.removeLast() }
        apply(.dragEnded)
        guard let stroke = strokes.last, stroke.count > 1, let resolveStroke else { return }
        let index = strokes.count - 1
        let requestSession = session
        resolving.append(Task { [weak self] in
            let captured = await resolveStroke(stroke)
            guard let self, !Task.isCancelled, self.session == requestSession, let captured else { return }
            self.drawnByStroke[index] = captured
        })
    }

    /// Hands the strokes to the sender and fades the trail out 600 ms later.
    func takeStrokes() -> [[CGPoint]] {
        let taken = strokes
        strokesFading = true
        fadeTimer?.cancel()
        fadeTimer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self else { return }
            self.strokes = []
            self.strokesFading = false
        }
        return taken
    }

    private func clearStrokes() {
        fadeTimer?.cancel()
        fadeTimer = nil
        strokes = []
        strokesFading = false
        drawnByStroke = [:]
        resolving.forEach { $0.cancel() }
        resolving = []
    }

    func apply(_ event: WalyState.Event) {
        guard let next = state.next(event) else { return }
        WalyDebugLog.write("state \(state.rawValue) → \(next.rawValue) on \(event)")
        state = next
        planning = false
        if next == .summoned || event == .cancel {
            target = nil
            failed = false
        } else if next == .thinking || next == .working || next == .needsYou || (next == .done && !resultIsShowing) {
            failed = false
        }
        stateTimer?.cancel()
        // A bubble outlives resting: replies often land just before Orion goes idle, and
        // clearing here left about 2 s to read them. esc or the next ⌥ tap clears it.
        if let timeout = next.timeout {
            stateTimer = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled, let self, self.state == next else { return }
                self.apply(.timeout)
            }
        }
    }

    /// Refreshes a working bubble (a timer tick) without reading it aloud again.
    /// Does nothing once the work has ended or the bubble was replaced by something else.
    func updateProgress(_ text: String) {
        guard state == .working, reply?.style == .bubble else { return }
        reply = WalyReply(text: text, style: .bubble)
    }

    func say(_ reply: WalyReply) {
        say(reply, result: false)
    }

    /// The request's result. It stays for about six seconds, and longer while the pointer is on it.
    func showResult(_ message: WalyResultMessage, failed: Bool = false) {
        self.failed = failed
        resultFocus = message.focus
        resultHovering = false
        say(.pill(message.text), result: true)
    }

    /// The pointer entered or left the result. While it rests there, the message does not fade.
    func setResultHover(_ hovering: Bool) {
        guard resultIsShowing, let reply else { return }
        resultHovering = hovering
        replyTimer?.cancel()
        guard !hovering else { return }
        armReplyTimer(reply, after: WalyResultSummary.lifetime)
    }

    func openResult() {
        guard resultIsShowing else { return }
        onOpenResult?(resultFocus)
    }

    private func say(_ reply: WalyReply, result: Bool) {
        if !result {
            resultIsShowing = false
            resultFocus = .none
            resultHovering = false
        } else {
            resultIsShowing = true
        }
        self.reply = reply
        record(reply.text)
        if !state.isListening { speaker?(reply.text) }
        replyTimer?.cancel()
        let lifetime = result ? WalyResultSummary.lifetime : (reply.style == .pill ? Self.pillLifetime : nil)
        guard let lifetime else { return }
        armReplyTimer(reply, after: lifetime)
    }

    private func armReplyTimer(_ reply: WalyReply, after: Duration) {
        replyTimer?.cancel()
        replyTimer = Task { [weak self] in
            try? await Task.sleep(for: after)
            guard !Task.isCancelled, let self, self.reply == reply, !self.resultHovering else { return }
            self.reply = nil
        }
    }

    /// Tests: wait for the current start or stop to finish.
    func settle() async { await work?.value }

    private func beginSession() {
        // A long job, including one still planning, keeps its task. The new request gets the figure.
        if let work, state == .working || state == .thinking || state == .needsYou {
            background[session] = work
        }
        stopSpeaking?() // The microphone must not hear Waly. The earlier request keeps its tracker.
        session += 1
        clearStrokes()
        apply(.tap)
        anchor = pointer
        reply = nil
    }

    /// The capsule is hidden: Orion left the foreground, was minimised, moved to another Space,
    /// or opened a dialog. This turns the microphone off and keeps any words and circles as the
    /// draft. Sent requests keep running.
    func applicationResignedActive() {
        backgrounded = true
        if state == .listening || state == .pointing {
            Task { await keepListeningAsDraft() }
            return
        }
        guard state == .summoned else { return }
        prepareClose?.cancel()
        prepareClose = Task { [weak self] in
            guard let self else { return }
            await self.settle()
            guard self.backgrounded else { return }
            try? await Task.sleep(for: .seconds(1))
            guard self.backgrounded, self.state == .listening || self.state == .summoned || self.state == .pointing else { return }
            await self.keepListeningAsDraft()
            if self.micOpen {
                self.listener.cancel()
                self.micOpen = false
                self.showCursor(false)
                if self.state.next(.cancel) != nil { self.apply(.cancel) }
            }
        }
    }

    /// The capsule is showing again. Listening does not resume.
    /// A summon that never opened the microphone may start it again.
    func applicationBecameActive() {
        backgrounded = false
        prepareClose?.cancel()
        prepareClose = nil
        guard state == .summoned, !micOpen else { return }
        let session = session
        micOpen = true
        work = Task { [weak self] in await self?.openMic(session: session) }
    }

    /// Opens the microphone for a summon. The capsule is hidden while Orion is away, so a mic that
    /// opens then is closed again, and opened once more if Orion came back while it was closing.
    private func openMic(session: Int) async {
        do throws(WalyListenerFailure) {
            while true {
                try await listener.start()
                guard self.session == session, state == .summoned else { return }
                guard backgrounded else { break }
                _ = await listener.stop()
                guard self.session == session, state == .summoned else { return }
                if backgrounded {
                    micOpen = false
                    return
                }
            }
            apply(.ready)
        } catch {
            guard self.session == session else { return }
            micOpen = false
            showCursor(false)
            say(WalyReply(text: error.message, style: .bubble))
            showFailure()
        }
    }

    private func summon() {
        collapse()
        beginSession()
        let session = session
        // One question at a time: its words and its buttons must be the same one's.
        if prompt == nil, let question = takePendingQuestion?() ?? takeQueuedQuestion() {
            say(question)
        }
        showCursor(true)
        micOpen = true
        work = Task { [weak self] in
            guard let self else { return }
            _ = await self.micRelease?.value
            guard self.session == session, !Task.isCancelled else { return }
            await self.openMic(session: session)
        }
    }

    private func send() {
        // Tapped again before the microphone opened (permission prompt, model download):
        // stop the start so the microphone never turns on after the second tap.
        if state == .summoned {
            session += 1
            work?.cancel()
            work = nil
            listener.cancel()
            micOpen = false
            apply(.tap) // → thinking
            anchor = pointer
            showCursor(false)
            say(.pill("Didn't catch that. Tap ⌥ and try again"))
            apply(.nothingHeard)
            return
        }
        let requestSession = session
        let previous = work
        apply(.tap) // → thinking
        let strokes = takeStrokes() // Before the async work: the trail starts fading now.
        anchor = pointer
        showCursor(false)
        if reply?.style == .bubble { reply = nil }
        dismissLostMicrophonePrompt()
        let release = Task { [weak self] () -> String in
            await previous?.value
            guard let self else { return "" }
            let text = await self.listener.stop()
            if self.session == requestSession { self.micOpen = false }
            return text
        }
        micRelease = release
        work = Task { [weak self] in
            let text = await release.value
            guard let self else { return }
            defer { self.background[requestSession] = nil }
            // A newer summon leaves this request running. Esc on this session is what stops it.
            guard !self.isStopped(requestSession), !Task.isCancelled else { return }
            guard !text.isEmpty else {
                if self.ownsFigure(requestSession) {
                    self.say(.pill("Didn't catch that. Tap ⌥ and try again"))
                    self.apply(.nothingHeard)
                }
                return
            }
            await self.submit(text, strokes: strokes, session: requestSession)
        }
    }

    private func takeQueuedQuestion() -> WalyReply? {
        defer { queuedQuestion = nil }
        return queuedQuestion
    }

    /// Drops a chip that never got past choosing steps. A result parked on that chip stays up.
    private func endPlanningIfUnchanged(session: Int) {
        guard let job = jobs.running.first(where: { $0.session == session }) else { return }
        guard job.tool == "plan", job.progress == WalyJobs.planningProgress else { return }
        endJob(session: session)
    }

    /// The result stays on this job's chip for a few seconds, then the chip goes away.
    private func parkResult(session: Int, text: String) {
        if jobs.start(session: session, title: text, tool: "done", targets: [], progress: text) == nil {
            showResult(WalyResultMessage(text: text, focus: .none))
            return
        }
        record(text)
        Task { [weak self] in
            try? await Task.sleep(for: WalyResultSummary.lifetime)
            guard let self else { return }
            guard self.jobs.running.contains(where: { $0.session == session && $0.progress == text }) else { return }
            self.endJob(session: session)
        }
    }

    private func showCursor(_ shown: Bool) {
        guard shown != cursorShown else { return }
        cursorShown = shown
        cursor(shown)
    }
}
