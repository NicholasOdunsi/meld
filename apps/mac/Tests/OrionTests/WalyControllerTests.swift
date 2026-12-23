import AppKit
import Testing
import OrionAppCore
import WebKit
@testable import Orion

@MainActor
final class FakeListener: WalyListening {
    var transcript = ""
    var isPreparing = false
    var failure: WalyListenerFailure?
    var heard = ""
    var started = 0, stopped = 0, cancelled = 0
    /// When true, each `start()` waits until `release()` lets it through (oldest first).
    var holdStart = false
    private var held: [CheckedContinuation<Void, Never>] = []

    func start() async throws(WalyListenerFailure) {
        started += 1
        if holdStart { await withCheckedContinuation { held.append($0) } }
        if let failure { throw failure }
    }
    func release() { if !held.isEmpty { held.removeFirst().resume() } }
    func stop() async -> String { stopped += 1; return heard }
    func cancel() { cancelled += 1 }
    var lost: (@MainActor () -> Void)?
    func whenMicrophoneLost(_ handler: @escaping @MainActor () -> Void) { lost = handler }
}

@MainActor
struct WalyControllerTests {
    private func make() -> (WalyController, FakeListener, CursorLog) {
        let listener = FakeListener()
        let log = CursorLog()
        let controller = WalyController(listener: listener, cursor: { log.events.append($0) })
        return (controller, listener, log)
    }

    @Test func tapListensThenTapSends() async {
        let (waly, listener, cursor) = make()
        var sent: [String] = []
        waly.onSend = { text, _ in sent.append(text) }
        waly.tap()
        await waly.settle()
        #expect(waly.state == .listening)
        #expect(listener.started == 1)
        #expect(cursor.events == [true])
        listener.heard = "make the hero bigger"
        waly.tap()
        await waly.settle()
        #expect(sent == ["make the hero bigger"])
        #expect(waly.state == .thinking)
        #expect(cursor.events == [true, false])
    }

    @Test func aLostMicrophoneSaysSoAndTapStillSendsWhatWasHeard() async {
        let (waly, listener, _) = make()
        var sent: [String] = []
        waly.onSend = { text, _ in sent.append(text) }
        waly.tap(); await waly.settle()
        #expect(waly.state == .listening)
        listener.lost?()
        #expect(waly.reply == WalyReply(text: WalyController.microphoneLostMessage, style: .bubble))
        listener.heard = "make it blue"
        waly.tap(); await waly.settle()
        #expect(sent == ["make it blue"])
    }

    @Test func aLostMicrophoneAfterSendingSaysNothing() async {
        let (waly, listener, _) = make()
        waly.tap(); await waly.settle()
        listener.heard = "hello"
        waly.tap(); await waly.settle()
        let before = waly.reply
        listener.lost?()
        #expect(waly.reply == before)
    }

    @Test func stoppingAfterALostMicrophoneClearsTheLostMicMessage() async {
        let (waly, listener, _) = make()
        waly.tap(); await waly.settle()
        listener.transcript = "Make it blue"
        listener.heard = "Make it blue"
        listener.lost?()
        #expect(waly.reply?.text == WalyController.microphoneLostMessage)
        #expect(waly.messages.map(\.text).contains(WalyController.microphoneLostMessage))
        await waly.keepListeningAsDraft()
        #expect(waly.reply == nil)
        #expect(!waly.messages.map(\.text).contains(WalyController.microphoneLostMessage))
        #expect(waly.draft == "Make it blue")
        #expect(!waly.state.isListening)
    }

    @Test func sendingAfterALostMicrophoneClearsTheLostMicMessage() async {
        let (waly, listener, _) = make()
        var sent: [String] = []
        waly.onSend = { text, _ in sent.append(text) }
        waly.tap(); await waly.settle()
        listener.heard = "Make it blue"
        listener.lost?()
        #expect(waly.reply?.text == WalyController.microphoneLostMessage)
        #expect(waly.messages.map(\.text).contains(WalyController.microphoneLostMessage))
        waly.tap(); await waly.settle()
        #expect(sent == ["Make it blue"])
        #expect(waly.reply?.text != WalyController.microphoneLostMessage)
        #expect(!waly.messages.map(\.text).contains(WalyController.microphoneLostMessage))
        #expect(waly.messages.map(\.text).contains("Make it blue"))
    }

    @Test func expandingAfterALostMicrophoneClearsTheLostMicMessage() async {
        let (waly, listener, _) = make()
        waly.tap(); await waly.settle()
        listener.heard = "Make it blue"
        listener.lost?()
        #expect(waly.messages.map(\.text).contains(WalyController.microphoneLostMessage))
        await waly.expandChat()
        #expect(waly.chatOpen)
        #expect(waly.reply == nil)
        #expect(!waly.messages.map(\.text).contains(WalyController.microphoneLostMessage))
        #expect(waly.draft == "Make it blue")
    }

    @Test func switchingAwayAfterALostMicrophoneClearsTheLostMicMessage() async {
        let (waly, listener, _) = make()
        waly.tap(); await waly.settle()
        listener.heard = "Make it blue"
        listener.lost?()
        #expect(waly.messages.map(\.text).contains(WalyController.microphoneLostMessage))
        waly.applicationResignedActive()
        for _ in 0..<50 where waly.state.isListening || waly.finishing {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(waly.reply == nil)
        #expect(!waly.messages.map(\.text).contains(WalyController.microphoneLostMessage))
        #expect(waly.draft == "Make it blue")
        #expect(!waly.state.isListening)
    }

    @Test func silenceIsDidntCatchThat() async {
        let (waly, listener, _) = make()
        waly.tap(); await waly.settle()
        listener.heard = ""
        waly.tap(); await waly.settle()
        #expect(waly.state == .didntCatch)
        #expect(waly.reply == .pill("Didn't catch that. Tap ⌥ and try again"))
    }

    @Test func windowDragPassesOnlyCompletedStrokesToTheVoiceRequest() async {
        let (waly, listener, _) = make()
        let observer = WalyInputObserver.ObserverView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        observer.controller = waly
        let start = CGPoint(x: 20, y: 30)
        let corner = CGPoint(x: 100, y: 30)
        let end = CGPoint(x: 100, y: 90)
        var sent: [[CGPoint]] = []
        waly.onSend = { _, strokes in sent = strokes }

        #expect(!observer.trackStroke(.leftMouseDown, at: start))
        waly.tap()
        await waly.settle()
        #expect(observer.trackStroke(.leftMouseDown, at: start))
        #expect(observer.trackStroke(.leftMouseDragged, at: CGPoint(x: 21, y: 31)))
        #expect(observer.trackStroke(.leftMouseUp, at: start))
        #expect(waly.strokes.isEmpty)
        #expect(observer.trackStroke(.leftMouseDown, at: start))
        #expect(observer.trackStroke(.leftMouseDragged, at: corner))
        #expect(waly.state == .pointing)
        #expect(observer.trackStroke(.leftMouseUp, at: end))
        #expect(waly.state == .listening)

        listener.heard = "make this blue"
        waly.tap()
        await waly.settle()
        #expect(sent == [[start, corner, end]])
        #expect(waly.strokesFading)
    }

    @Test func browserCaptureNamesTheButtonAndExportsTheCircledRegion() async throws {
        let page = WebPage()
        let html = """
        <button style="position:absolute; left:30px; top:30px; padding:20px">
            <span>Sign up</span>
        </button>
        """
        for try await event in page.load(html: html) {
            if event == .finished { break }
        }
        let frame = CGRect(x: 100, y: 70, width: 300, height: 300)
        let clip = CGRect(x: 130, y: 100, width: 85, height: 55)
        let capture = await WalyCapture.browser(page, rect: clip, frame: frame)
        #expect(capture.detail == "button “Sign up”")
        let data = try #require(capture.png)
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }

    @Test func circlesAndThePointerFindThePaneInWorkspaceCoordinates() async throws {
        let model = WorkspaceModel()
        model.request(.browser)
        model.paneRects[.browser] = CGRect(x: 16, y: 16, width: 600, height: 400)
        var asked: [CGRect] = []
        model.captures[.browser] = WalyPaneCapture { rect in
            asked.append(rect)
            return (nil, "button “Sign up”")
        }
        let stroke = [CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 100), CGPoint(x: 200, y: 150)]
        let circles = await WalyCapture.circles(for: [stroke], model: model)
        #expect(circles.map(\.circle) == [WalyCircle(tool: .browser, detail: "button “Sign up”")])
        #expect(asked.first == CGRect(x: 100, y: 100, width: 100, height: 50))

        let pointer = CGPoint(x: 300, y: 200)
        let pointed = try #require(await WalyCapture.pointed(at: pointer, model: model))
        #expect(pointed.circle == WalyCircle(tool: .browser, detail: "button “Sign up”"))
        let area = try #require(asked.last)
        #expect(area.midX == pointer.x && area.midY == pointer.y)

        // Outside every pane (the plain surface, the tool palette): nothing to name.
        #expect(await WalyCapture.pointed(at: CGPoint(x: 5, y: 5), model: model) == nil)
        #expect(await WalyCapture.circles(for: [[CGPoint(x: 2, y: 2), CGPoint(x: 8, y: 8)]], model: model).isEmpty)
    }

    @Test func escCancelsListening() async {
        let (waly, listener, cursor) = make()
        waly.tap(); await waly.settle()
        waly.cancel()
        #expect(waly.state == .resting)
        #expect(listener.cancelled >= 1)
        #expect(cursor.events == [true, false])
    }

    @Test func refusedMicrophoneExplainsInABubble() async {
        let (waly, listener, cursor) = make()
        listener.failure = .microphoneDenied
        waly.tap(); await waly.settle()
        #expect(waly.state == .needsYou)
        #expect(waly.reply == WalyReply(text: WalyListenerFailure.microphoneDenied.message, style: .bubble))
        #expect(cursor.events == [true, false])
    }

    @Test func aDroppedQuestionShowsOnSummon() async {
        let (waly, _, _) = make()
        let model = WorkspaceModel()
        model.waly = WalyReply(text: "What do you want me to do with brief.pdf?", style: .bubble)
        waly.takePendingQuestion = { model.takeWalyQuestion() }
        waly.tap(); await waly.settle()
        #expect(waly.reply?.text == "What do you want me to do with brief.pdf?")
        #expect(model.waly == nil)
    }

    @Test func aDroppedQuestionStaysWithItsProject() async {
        let (waly, _, _) = make()
        let a = WorkspaceModel(), b = WorkspaceModel()
        let current = CurrentProject(a)
        waly.takePendingQuestion = { current.model.takeWalyQuestion() }
        a.waly = WalyReply(text: "What do you want me to do with brief.pdf?", style: .bubble)
        current.model = b // switch project before summoning
        waly.cancel()
        waly.tap(); await waly.settle()
        #expect(waly.reply == nil)
        waly.cancel()
        current.model = a
        waly.tap(); await waly.settle()
        #expect(waly.reply?.text == "What do you want me to do with brief.pdf?")
    }

    @Test func aSecondTapBeforeTheMicOpensNeverStartsIt() async {
        let (waly, listener, cursor) = make()
        var sent: [String] = []
        waly.onSend = { text, _ in sent.append(text) }
        listener.holdStart = true
        listener.heard = "hello"
        waly.tap()
        await drain()
        waly.tap() // still waiting for permission / the speech model
        #expect(listener.cancelled == 1)
        #expect(waly.state == .didntCatch)
        #expect(waly.reply == .pill("Didn't catch that. Tap ⌥ and try again"))
        #expect(cursor.events == [true, false])
        listener.release() // the start finishes late
        await drain()
        #expect(listener.stopped == 0)
        #expect(sent.isEmpty)
        #expect(waly.state == .didntCatch)
    }

    @Test func aSendIsNoLongerCurrentAfterEscAndSummon() async {
        let (waly, listener, _) = make()
        var session: Int?
        waly.onSend = { [weak waly] _, _ in session = waly?.session }
        listener.heard = "make it blue"
        waly.tap(); await waly.settle()
        waly.tap(); await waly.settle()
        guard let sent = session else { Issue.record("onSend was not called"); return }
        #expect(waly.isCurrent(sent))
        waly.cancel()
        waly.tap(); await waly.settle()
        #expect(!waly.isCurrent(sent))
    }

    /// The owner couldn't read replies: a question bubble arrived, Orion went idle half a
    /// second later, and resting 2 s after that wiped the bubble.
    @Test func aBubbleStaysAfterWalyRestsUntilDismissed() {
        let (waly, _, _) = make()
        waly.apply(.tap); waly.apply(.tap) // summoned → thinking
        waly.apply(.working)
        waly.say(WalyReply(text: "Which onboarding plan do you mean?", style: .bubble))
        waly.apply(.needsYou)
        waly.apply(.done)
        waly.apply(.timeout) // done → resting
        #expect(waly.state == .resting)
        #expect(waly.reply?.text == "Which onboarding plan do you mean?")
        waly.cancel() // esc
        #expect(waly.reply == nil)
    }

    @Test func progressShowsATimerAndWhatToExpect() {
        #expect(WalyProgress.text("Designing Settings…", elapsed: .seconds(3), typical: "3–6 minutes")
                == "Designing Settings…\nThis usually takes 3–6 minutes. You can keep working.")
        #expect(WalyProgress.text("Designing Settings…", elapsed: .seconds(83), typical: "3–6 minutes")
                == "Designing Settings… 1:23\nThis usually takes 3–6 minutes. You can keep working.")
        #expect(WalyProgress.text("Writing your doc…", elapsed: .seconds(605), typical: "about a minute")
                == "Writing your doc… 10:05\nThis usually takes about a minute. You can keep working.")
    }

    /// Each timer tick re-typed the whole bubble from the first letter.
    @Test func aTimerTickDoesNotRetypeTheBubble() {
        let a = "Writing your doc… 0:20\nThis usually takes under a minute."
        let b = "Writing your doc… 0:21\nThis usually takes under a minute."
        #expect(WalyBubble.keep(shown: a.count, of: a, for: b) == b.count)
        #expect(WalyBubble.keep(shown: 5, of: a, for: b) == 5) // still typing: carry on
        #expect(WalyBubble.keep(shown: a.count, of: a, for: "Which plan do you mean?") == 0)
        #expect(WalyBubble.keep(shown: 0, of: "", for: a) == 0)
    }

    /// Asking Waly something new mid-job used to throw the running doc away.
    @Test func aNewSummonKeepsRunningJobsButEscStopsThem() async {
        let (waly, _, _) = make()
        waly.apply(.tap); waly.apply(.tap); waly.apply(.working)
        let cancels = waly.cancels
        let session = waly.session
        waly.tap(); await waly.settle() // ask for something else
        #expect(waly.cancels == cancels)
        #expect(!waly.isCurrent(session)) // the bubble is the new request's now
        waly.cancel() // esc while listening: the background job is not the focused one
        #expect(waly.cancels == cancels + 1)
        #expect(!waly.isStopped(session))
    }

    @Test func escCancelsTheFocusedJobAndLeavesTheOtherRunning() {
        let (waly, _, _) = make()
        waly.apply(.tap); waly.apply(.tap); waly.apply(.working)
        let session = waly.session
        #expect(waly.beginJob(session: session, title: "Plan A Picnic", tool: "design_flow",
                              targets: [WalyJobTarget(kind: .doc, id: "plan")], progress: "Planning…"))
        #expect(waly.beginJob(session: session + 9, title: "Fonts", tool: "make_board",
                              targets: [], progress: "Making…"))
        waly.cancel()
        #expect(waly.isStopped(session))
        #expect(waly.jobs.running.map(\.title) == ["Fonts"])
        waly.cancelAll()
        #expect(waly.jobs.running.isEmpty)
    }

    @Test func progressUpdatesAreNotReadAloud() {
        let (waly, _, _) = make()
        var spoken: [String] = []
        waly.speaker = { spoken.append($0) }
        waly.apply(.tap); waly.apply(.tap); waly.apply(.working)
        waly.say(WalyReply(text: "Designing Settings…", style: .bubble))
        waly.updateProgress("Designing Settings… 0:10")
        #expect(waly.reply?.text == "Designing Settings… 0:10")
        #expect(spoken == ["Designing Settings…"])
        waly.apply(.done)
        waly.updateProgress("Designing Settings… 0:12") // a late tick after the work ended
        #expect(waly.reply?.text == "Designing Settings… 0:10")
    }

    @Test func tappingAgainClearsTheBubble() async {
        let (waly, _, _) = make()
        waly.apply(.tap); waly.apply(.tap) // summoned → thinking
        waly.say(WalyReply(text: "Which one?", style: .bubble))
        waly.apply(.needsYou)
        waly.tap(); await waly.settle()
        #expect(waly.state == .listening)
        #expect(waly.reply == nil)
    }

    /// A tap while Waly is choosing steps starts a new listen. The first request keeps its chip,
    /// and its result still arrives without taking the figure away from the microphone.
    @Test func tapDuringThinkingKeepsTheJobAndItsDoneArrives() async throws {
        let (waly, listener, _) = make()
        let hold = Hold()
        waly.onSend = { _, _ in await hold.park() }
        listener.heard = "plan the picnic"
        waly.tap(); await waly.settle()
        waly.tap()
        await until { waly.jobs.running.count == 1 && hold.count == 1 }
        let jobA = try #require(waly.jobs.running.first)
        #expect(jobA.progress == WalyJobs.planningProgress)
        #expect(waly.state == .thinking)
        waly.tap(); await waly.settle()
        #expect(waly.state == .listening)
        #expect(!waly.isStopped(jobA.session))
        #expect(waly.jobs.running.contains { $0.session == jobA.session })

        listener.heard = "and the fonts"
        waly.tap()
        await until { waly.jobs.running.count == 2 && hold.count == 2 }
        #expect(waly.state == .thinking)
        waly.tap(); await waly.settle()
        #expect(waly.state == .listening)
        let chips = waly.jobs.beside(waly.session)
        #expect(chips.count == 2)
        #expect(Set(chips.map(\.title)).count == 2)
        #expect(chips.allSatisfy { $0.progress == WalyJobs.planningProgress })
        #expect(chips.allSatisfy { !waly.isStopped($0.session) })

        waly.finishRequest(session: jobA.session, result: WalyResultMessage(text: "Planned the picnic", focus: .none), allowDone: true)
        #expect(waly.resultIsShowing)
        #expect(waly.reply?.text == "Planned the picnic")
        #expect(waly.state == .listening)
        #expect(waly.jobs.running.contains { $0.session != jobA.session })
        #expect(!waly.jobs.running.contains { $0.session == jobA.session })

        hold.release()
        hold.release()
        await until { hold.count == 0 }
    }
}

/// Parks request tasks so a test can summon again while they are still planning.
@MainActor private final class Hold {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    var count: Int { waiting.count }
    func park() async { await withCheckedContinuation { waiting.append($0) } }
    func release() {
        guard !waiting.isEmpty else { return }
        waiting.removeFirst().resume()
    }
}

@MainActor private func until(_ ready: () -> Bool) async {
    for _ in 0..<200 where !ready() { await Task.yield() }
}

extension WalyControllerTests {
    /// Lets released listener tasks run to completion.
    private func drain() async { for _ in 0..<20 { await Task.yield() } }

    @Test func cancelThenSummonAgainListens() async {
        let (waly, listener, _) = make()
        waly.tap(); await waly.settle()
        waly.cancel()
        waly.tap(); await waly.settle()
        #expect(waly.state == .listening)
        #expect(listener.cancelled >= 1)
    }

    @Test func anOldStartCannotMakeANewSummonReady() async {
        let (waly, listener, _) = make()
        listener.holdStart = true
        waly.tap()
        await drain()
        waly.cancel()
        waly.tap()
        await drain()
        listener.release() // the first summon's start finishes late
        await drain()
        #expect(waly.state == .summoned)
        listener.release()
        await waly.settle()
        #expect(waly.state == .listening)
    }

    @Test func anOldStartFailureLeavesNoBubble() async {
        let (waly, listener, cursor) = make()
        listener.holdStart = true
        listener.failure = .microphoneDenied
        waly.tap()
        await drain()
        waly.cancel()
        listener.release()
        await drain()
        #expect(waly.state == .resting)
        #expect(waly.reply == nil)
        #expect(cursor.events == [true, false])
    }

    @Test func escInThinkingIgnoresTheLateTranscript() async {
        let (waly, listener, _) = make()
        var sent: [String] = []
        waly.onSend = { text, _ in sent.append(text) }
        listener.holdStart = true
        listener.heard = "too late"
        waly.tap()
        await drain()
        waly.tap() // thinking, still waiting for start
        waly.cancel()
        listener.release()
        await drain()
        #expect(sent.isEmpty)
        #expect(waly.state == .resting)
        #expect(waly.reply == nil)
    }

    @Test func escClearsAFadingPill() {
        let (waly, _, _) = make()
        waly.say(.pill("Done"))
        waly.cancel()
        #expect(waly.reply == nil)
    }

    @Test func cancelTearsDownEvenWithNothingToCancel() async {
        let (waly, listener, cursor) = make()
        listener.holdStart = true
        waly.tap()
        await drain()
        waly.tap() // thinking: mic still opening
        waly.cancel()
        waly.cancel() // a second cancel (e.g. leaving the workspace) is harmless
        #expect(listener.cancelled == 1)
        #expect(cursor.events == [true, false])
        listener.release()
        await drain()
    }
}

extension WalyControllerTests {
    private typealias Message = (id: String, orion: Bool, text: String)

    /// Messages get one-second-apart timestamps so `decode`'s sort keeps their order.
    private func stream(messages: [Message], busy: Bool = false, room: String = "r") -> StreamSnapshot? {
        StreamSnapshot.decode([
            "roomId": room, "projectId": "p", "currentUserName": "Me", "orionBusy": busy,
            "send": ["canSend": true],
            "messages": messages.enumerated().map { index, message in
                ["id": message.id, "authorName": message.orion ? "Orion" : "Me",
                 "authorKind": message.orion ? "orion" : "human", "text": message.text,
                 "createdAt": "2026-11-27T10:00:\(String(format: "%02d", index))Z", "delivery": "sent"]
            },
            "stars": [[String: Any]](),
        ])
    }

    @Test func repliesDriveWaly() async {
        let (waly, _, _) = make()
        waly.apply(.tap); waly.apply(.tap) // → thinking
        waly.track(knownMessageIDs: [])
        #expect(waly.isAwaitingReply)
        let me: Message = ("me", false, "hi")
        let answer: Message = ("a", true, "Which colour?")
        let first = stream(messages: [me])
        #expect(first != nil)
        waly.observe(first)
        #expect(waly.state == .working)
        waly.observe(stream(messages: [me, answer]))
        #expect(waly.state == .needsYou)
        #expect(waly.reply == WalyReply(text: "Which colour?", style: .bubble))
    }

    @Test func aBusyAcknowledgementKeepsTrackingUntilBusyEnds() async {
        let (waly, _, _) = make()
        waly.apply(.tap); waly.apply(.tap) // → thinking
        waly.track(knownMessageIDs: [])
        let me: Message = ("me", false, "write a welcome message")
        let ack: Message = ("a", true, "On it.")
        waly.observe(stream(messages: [me], busy: true))
        waly.observe(stream(messages: [me, ack], busy: true))
        #expect(waly.isAwaitingReply)
        #expect(waly.state == .working)
        waly.observe(stream(messages: [me, ack], busy: false))
        #expect(!waly.isAwaitingReply)
    }

    @Test func summoningAgainLeavesTheEarlierReplyOnItsJob() async {
        let (waly, _, _) = make()
        waly.apply(.tap); waly.apply(.tap)
        waly.track(knownMessageIDs: [])
        waly.tap(); await waly.settle()
        #expect(waly.state == .listening)
        #expect(waly.isAwaitingReply)
        let me: Message = ("me", false, "hi")
        let answer: Message = ("a", true, "Done. I changed the hero.")
        waly.observe(stream(messages: [me, answer]))
        #expect(waly.state == .listening)
        #expect(waly.reply?.text == "Done.")
        #expect(waly.resultIsShowing)
    }

    @Test func cancelStopsTracking() {
        let (waly, _, _) = make()
        waly.track(knownMessageIDs: [])
        waly.cancel()
        #expect(!waly.isAwaitingReply)
    }

    @Test func aDifferentRoomEndsTracking() async {
        let (waly, _, _) = make()
        waly.apply(.tap); waly.apply(.tap) // → thinking
        waly.track(knownMessageIDs: [])
        let me: Message = ("me", false, "hi")
        waly.observe(stream(messages: [me]))
        waly.observe(stream(messages: [me], room: "other"))
        #expect(!waly.isAwaitingReply)
    }

    @Test func aReplayedQuestionIsNotSpokenIntoTheMicrophone() async {
        let (waly, _, _) = make()
        var spoken: [String] = []
        var stops = 0
        waly.speaker = { spoken.append($0) }
        waly.stopSpeaking = { stops += 1 }
        let question = WalyReply(text: "What do you want me to do with brief.pdf?", style: .bubble)
        waly.takePendingQuestion = { question }
        waly.tap(); await waly.settle()
        #expect(waly.reply?.text == "What do you want me to do with brief.pdf?")
        #expect(spoken.isEmpty)
        #expect(stops == 1)
    }

    @Test func cancelStopsSpeaking() async {
        let (waly, _, _) = make()
        var stops = 0
        waly.stopSpeaking = { stops += 1 }
        waly.say(.pill("Done"))
        waly.cancel()
        #expect(stops == 1)
    }

    @Test func spokenRepliesUseTheSpeaker() {
        let (waly, _, _) = make()
        var spoken: [String] = []
        waly.speaker = { spoken.append($0) }
        waly.say(.pill("Done"))
        #expect(spoken == ["Done"])
    }
    @Test func strokesOnlyWhileListening() async {
        let (waly, _, _) = make()
        waly.beginStroke(at: .zero)
        #expect(waly.strokes.isEmpty)
        waly.tap(); await waly.settle()
        waly.beginStroke(at: CGPoint(x: 1, y: 1))
        #expect(waly.state == .pointing)
        waly.extendStroke(to: CGPoint(x: 5, y: 5))
        waly.endStroke()
        #expect(waly.state == .listening)
        #expect(waly.strokes == [[CGPoint(x: 1, y: 1), CGPoint(x: 5, y: 5)]])
        #expect(waly.takeStrokes().count == 1)
        #expect(waly.strokesFading)
    }

    @Test func inkShowsEvenWhileWalyIsStillGettingReady() {
        let (waly, _, _) = make()
        waly.tap() // summoned: the microphone has not opened yet
        #expect(waly.state == .summoned)
        waly.beginStroke(at: CGPoint(x: 1, y: 1))
        waly.extendStroke(to: CGPoint(x: 9, y: 9))
        #expect(waly.state == .pointing)
        #expect(waly.strokes == [[CGPoint(x: 1, y: 1), CGPoint(x: 9, y: 9)]])
    }

    @Test func circleBoundsCoverTheStroke() {
        #expect(WalyCapture.bounds(of: [CGPoint(x: 10, y: 20), CGPoint(x: 40, y: 5), CGPoint(x: 25, y: 60)])
                == CGRect(x: 10, y: 5, width: 30, height: 55))
    }

    @Test func sendHandsOverTheStrokes() async {
        let (waly, listener, _) = make()
        var got: [[CGPoint]] = []
        waly.onSend = { _, strokes in got = strokes }
        listener.heard = "what is this"
        waly.tap(); await waly.settle()
        waly.beginStroke(at: .zero); waly.extendStroke(to: CGPoint(x: 3, y: 3)); waly.endStroke()
        waly.tap(); await waly.settle()
        #expect(got == [[.zero, CGPoint(x: 3, y: 3)]])
        #expect(waly.strokesFading)
    }

    @Test func escClearsStrokes() async {
        let (waly, _, _) = make()
        waly.tap(); await waly.settle()
        waly.beginStroke(at: .zero); waly.extendStroke(to: CGPoint(x: 3, y: 3)); waly.endStroke()
        waly.cancel()
        #expect(waly.strokes.isEmpty)
    }
}

@MainActor final class CursorLog { var events: [Bool] = [] }

@MainActor final class CurrentProject {
    var model: WorkspaceModel
    init(_ model: WorkspaceModel) { self.model = model }
}
