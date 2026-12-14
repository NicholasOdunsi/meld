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
    /// Follows Orion's answer to the last request Waly sent.
    @ObservationIgnored private var tracker: WalyReplyTracker?
    /// The room the tracked request was sent in; a stream from any other room ends tracking.
    @ObservationIgnored private var trackedRoomID: String?

    static let pillLifetime: Duration = .seconds(4)

    init(listener: any WalyListening = WalyListener(),
         cursor: @escaping @MainActor (Bool) -> Void = { $0 ? WalyCursor.push() : WalyCursor.pop() }) {
        self.listener = listener
        self.cursor = cursor
    }

    /// ⌥ was tapped.
    func tap() {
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
        cancel()
        session += 1
        apply(.tap)
        apply(.tap)
        let requestSession = session
        work = Task { await operation(requestSession) }
    }

    /// True while nothing has summoned or cancelled Waly since `session` was read.
    func isCurrent(_ session: Int) -> Bool { self.session == session }

    /// Esc or leaving the project stopped this request. A newer summon does not.
    func isStopped(_ session: Int) -> Bool { stoppedSessions.contains(session) }

    func noteRun(_ session: Int) { liveSessions.insert(session) }

    func endRun(_ session: Int) {
        liveSessions.remove(session)
        background[session] = nil
    }

    /// Starts a long job unless this session already has one. False when three are already running.
    @discardableResult
    func beginJob(session: Int, title: String, tool: String, targets: [WalyJobTarget], progress: String) -> Bool {
        jobs.start(session: session, title: title, tool: tool, targets: targets, progress: progress) != nil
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
    var isAwaitingReply: Bool { tracker != nil }

    /// Call right after a successful send with the message IDs that existed before it.
    func track(knownMessageIDs: Set<String>) {
        tracker = WalyReplyTracker(knownMessageIDs: knownMessageIDs)
        trackedRoomID = nil
    }

    /// Call whenever the visible stream changes.
    func observe(_ stream: StreamSnapshot?) {
        guard let stream, var tracker else { return }
        if let trackedRoomID, trackedRoomID != stream.roomID {
            stopTracking()
            return
        }
        trackedRoomID = stream.roomID
        let events = tracker.update(messages: stream.messages, stars: stream.stars, busy: stream.orionBusy)
        self.tracker = tracker
        for event in events {
            switch event {
            case .say(let reply): say(reply)
            case .state(let event):
                apply(event)
                if event == .done || event == .stuck { stopTracking() }
            }
        }
    }

    private func stopTracking() {
        tracker = nil
        trackedRoomID = nil
    }

    /// esc: stop listening, or dismiss what Waly is showing.
    /// Also used when the workspace goes away, so it tears down the microphone
    /// and the wand cursor even when the state machine has nothing to cancel.
    /// Esc while a job has the bubble cancels that job. A job already moved to the chip keeps going.
    func cancel() {
        stopTracking()
        stopSpeaking?()
        clearStrokes()
        let cancellable = state.next(.cancel) != nil
        guard cancellable || cursorShown || micOpen || reply != nil else { return }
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
        if cancellable { apply(.cancel) }
    }

    /// Leaving the project or the workspace stops every job, including ones on the chip.
    func cancelAll() {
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
    }

    func apply(_ event: WalyState.Event) {
        guard let next = state.next(event) else { return }
        WalyDebugLog.write("state \(state.rawValue) → \(next.rawValue) on \(event)")
        state = next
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
    func showResult(_ message: WalyResultMessage) {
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

    private func summon() {
        // A long job keeps its task. The new request gets the bubble.
        if let work, state == .working || state == .thinking || state == .needsYou {
            background[session] = work
        }
        stopTracking() // A new request replaces what the bubble was showing.
        stopSpeaking?() // The microphone must not hear Waly.
        session += 1
        jobs = jobs // The chip shows jobs whose session is no longer current.
        let session = session
        clearStrokes()
        apply(.tap)
        anchor = pointer
        if let question = takePendingQuestion?() {
            say(question)
        } else {
            reply = nil
        }
        showCursor(true)
        micOpen = true
        work = Task { [weak self] in
            guard let self else { return }
            do throws(WalyListenerFailure) {
                try await self.listener.start()
                guard self.session == session, self.state == .summoned else { return }
                self.apply(.ready)
            } catch {
                guard self.session == session else { return }
                self.micOpen = false
                self.showCursor(false)
                self.say(WalyReply(text: error.message, style: .bubble))
                self.apply(.needsYou)
            }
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
        let session = session
        let previous = work
        apply(.tap) // → thinking
        let strokes = takeStrokes() // Before the async work: the trail starts fading now.
        anchor = pointer
        showCursor(false)
        if reply?.style == .bubble { reply = nil }
        work = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            defer { self.background[session] = nil }
            guard self.session == session else { return }
            let text = await self.listener.stop()
            guard self.session == session else { return }
            self.micOpen = false
            guard self.state == .thinking else { return }
            guard !text.isEmpty else {
                self.say(.pill("Didn't catch that. Tap ⌥ and try again"))
                self.apply(.nothingHeard)
                return
            }
            await self.onSend?(text, strokes)
        }
    }

    private func showCursor(_ shown: Bool) {
        guard shown != cursorShown else { return }
        cursorShown = shown
        cursor(shown)
    }
}
