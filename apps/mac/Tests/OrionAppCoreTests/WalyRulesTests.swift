import Foundation
import Testing
@testable import OrionAppCore

struct WalyRulesTests {
    // MARK: OptionTapDetector
    private let left: UInt16 = 58, right: UInt16 = 61, shift: UInt16 = 56

    @Test func quickLeftOrRightOptionIsATap() {
        for key in [left, right] {
            var d = OptionTapDetector()
            do { let result = d.flagsChanged(keyCode: key, option: true, otherModifiers: false, at: 10); #expect(!result) }
            do { let result = d.flagsChanged(keyCode: key, option: false, otherModifiers: false, at: 10.2); #expect(result) }
        }
    }

    @Test func heldOptionIsNotATap() {
        var d = OptionTapDetector()
        _ = d.flagsChanged(keyCode: left, option: true, otherModifiers: false, at: 10)
        do { let result = d.flagsChanged(keyCode: left, option: false, otherModifiers: false, at: 10.5); #expect(!result) }
    }

    @Test func optionWithAKeyIsNotATap() { // ⌥E types é
        var d = OptionTapDetector()
        _ = d.flagsChanged(keyCode: left, option: true, otherModifiers: false, at: 10)
        d.interrupt()
        do { let result = d.flagsChanged(keyCode: left, option: false, otherModifiers: false, at: 10.1); #expect(!result) }
    }

    @Test func optionWithAnotherModifierIsNotATap() {
        var d = OptionTapDetector()
        _ = d.flagsChanged(keyCode: left, option: true, otherModifiers: false, at: 10)
        _ = d.flagsChanged(keyCode: shift, option: true, otherModifiers: true, at: 10.05)
        _ = d.flagsChanged(keyCode: shift, option: true, otherModifiers: false, at: 10.1)
        do { let result = d.flagsChanged(keyCode: left, option: false, otherModifiers: false, at: 10.15); #expect(!result) }
    }

    @Test func bothOptionKeysTogetherIsNotATap() {
        var d = OptionTapDetector()
        _ = d.flagsChanged(keyCode: left, option: true, otherModifiers: false, at: 10)
        _ = d.flagsChanged(keyCode: right, option: true, otherModifiers: false, at: 10.05)
        do { let result = d.flagsChanged(keyCode: right, option: true, otherModifiers: false, at: 10.1); #expect(!result) }
        do { let result = d.flagsChanged(keyCode: left, option: false, otherModifiers: false, at: 10.15); #expect(!result) }
    }

    @Test func aTapAfterAFailedOneStillWorks() {
        var d = OptionTapDetector()
        _ = d.flagsChanged(keyCode: left, option: true, otherModifiers: false, at: 10)
        _ = d.flagsChanged(keyCode: left, option: false, otherModifiers: false, at: 11)
        _ = d.flagsChanged(keyCode: left, option: true, otherModifiers: false, at: 12)
        do { let result = d.flagsChanged(keyCode: left, option: false, otherModifiers: false, at: 12.1); #expect(result) }
    }

    // MARK: WalyState
    @Test func summonListenSendHappyPath() {
        var s = WalyState.resting
        for (event, expected) in [(WalyState.Event.tap, WalyState.summoned), (.ready, .listening), (.dragBegan, .pointing),
                                  (.dragEnded, .listening), (.tap, .thinking), (.working, .working),
                                  (.needsYou, .needsYou), (.tap, .summoned)] {
            s = s.next(event) ?? s
            #expect(s == expected)
        }
    }

    @Test func tapDuringThinkingSummonsAgain() {
        #expect(WalyState.thinking.next(.tap) == .summoned)
        #expect(!WalyState.thinking.isListening)
    }

    @Test func inkCanStartBeforeTheMicrophoneIsReady() {
        #expect(WalyState.summoned.next(.dragBegan) == .pointing)
        // If the microphone then fails, Waly must not stay stuck pointing.
        #expect(WalyState.pointing.next(.needsYou) == .needsYou)
    }

    @Test func illegalEventsAreIgnored() {
        #expect(WalyState.resting.next(.done) == nil)
        #expect(WalyState.listening.next(.done) == nil)
        #expect(WalyState.resting.next(.cancel) == nil)
    }

    @Test func cancelAndTimeouts() {
        #expect(WalyState.listening.next(.cancel) == .resting)
        #expect(WalyState.needsYou.next(.cancel) == .resting)
        #expect(WalyState.thinking.next(.nothingHeard) == .didntCatch)
        #expect(WalyState.thinking.next(.stuck) == .didntCatch)
        #expect(WalyState.done.timeout == .seconds(2))
        #expect(WalyState.didntCatch.timeout == .seconds(3))
        #expect(WalyState.listening.timeout == nil)
        #expect(WalyState.done.next(.timeout) == .resting)
        #expect(WalyState.done.next(.working) == .working)
        #expect(WalyState.summoned.next(.needsYou) == .needsYou) // permission refused
        #expect(WalyState.listening.isListening && WalyState.pointing.isListening && WalyState.summoned.isListening)
        #expect(!WalyState.resting.isVisible && WalyState.working.isVisible)
    }

    // MARK: WalyReply
    @Test func needsYouOrQuestionIsABubble() {
        #expect(WalyReply.classify("Shall I add a footer?", status: nil) == WalyReply(text: "Shall I add a footer?", style: .bubble))
        let long = "I made two versions. Which do you prefer, the dark one or the light one."
        #expect(WalyReply.classify(long, status: .needs_you) == WalyReply(text: long, style: .bubble))
    }

    @Test func plainMessagesBecomeShortPills() {
        #expect(WalyReply.classify("Done. I changed the hero and the footer.", status: .done) == WalyReply(text: "Done.", style: .pill))
        let long = String(repeating: "word ", count: 30)
        let pill = WalyReply.classify(long, status: nil)
        #expect(pill.style == .pill)
        #expect(pill.text.count == WalyReply.maxPillLength)
        #expect(pill.text.hasSuffix("…"))
        #expect(WalyReply.classify("   ", status: .done) == WalyReply(text: "Done", style: .pill))
    }

    // MARK: WalyIntent
    @Test func openIntents() {
        #expect(WalyIntent.parse("Open canvas") == (tool: .canvas, rest: ""))
        #expect(WalyIntent.parse("show the browser and go to apple.com") == (tool: .browser, rest: "go to apple.com"))
        #expect(WalyIntent.parse("New doc. Write a brief for the launch") == (tool: .docs, rest: "Write a brief for the launch"))
        #expect(WalyIntent.parse("open terminal") == (tool: nil, rest: "open terminal"))
        #expect(WalyIntent.parse("make the button bigger") == (tool: nil, rest: "make the button bigger"))
        #expect(WalyIntent.parse("opening canvases is fun") == (tool: nil, rest: "opening canvases is fun"))
    }

    @Test func websiteEditCommandRequiresAnExplicitPrefix() {
        #expect(WalyIntent.websiteEditPrompt("Edit the website. Make the sign-up button blue.") == "Make the sign-up button blue.")
        #expect(WalyIntent.websiteEditPrompt("edit the website") == "")
        #expect(WalyIntent.websiteEditPrompt("Can you edit the website?") == nil)
        #expect(WalyIntent.websiteEditPrompt("Make this blue") == nil)
    }

    @Test func developmentServerRequestsCanFollowRepositoryInstructions() {
        #expect(WalyIntent.startsDevelopmentServer("Understand this repo, then start the development server."))
        #expect(WalyIntent.startsDevelopmentServer("Spin up a local dev server"))
        #expect(WalyIntent.startsDevelopmentServer("Set up the repo."))
        #expect(!WalyIntent.startsDevelopmentServer("Understand the repo."))
        #expect(!WalyIntent.startsDevelopmentServer("What is a dev server?"))
        #expect(WalyIntent.viewsStagedLink("Open it."))
        #expect(!WalyIntent.viewsStagedLink("What does this link do?"))
        #expect(WalyIntent.editsSelection("Make this blue"))
        #expect(!WalyIntent.editsSelection("What does this button do?"))
    }

    // MARK: WalyRequest
    @Test func requestBodyCarriesContext() {
        let body = WalyRequest.body(transcript: "make this bigger", openTools: [.docs, .canvas], focused: .docs,
                                    docsName: "brief.pdf",
                                    circles: [WalyCircle(tool: .canvas, detail: nil), WalyCircle(tool: .browser, detail: "button “Sign up”")])
        #expect(body == "make this bigger\n\nWorkspace: Open panes: Docs (brief.pdf, focused), Canvas. Circled: Canvas; Browser button “Sign up”.")
        #expect(WalyRequest.body(transcript: "hi", openTools: [], focused: nil, docsName: nil, circles: []) == "hi")
    }

    @Test func requestBodyNamesWhatThePointerWasOnWhenNothingWasCircled() {
        let body = WalyRequest.body(transcript: "Make this blue", openTools: [], focused: nil, docsName: nil,
                                    circles: [], pointedAt: WalyCircle(tool: .browser, detail: "button “Sign up”"))
        #expect(body == "Make this blue\n\nWorkspace: Pointer on: Browser button “Sign up”.")
    }

    @Test func pointingWordsAreRecognised() {
        #expect(WalyIntent.refersToSomethingOnScreen("Make this blue"))
        #expect(WalyIntent.refersToSomethingOnScreen("What is that?"))
        #expect(WalyIntent.refersToSomethingOnScreen("move it left"))
        #expect(!WalyIntent.refersToSomethingOnScreen("Make the sign up button blue"))
        #expect(!WalyIntent.refersToSomethingOnScreen("Thistle and hither"))
    }

    // MARK: WalyReplyTracker
    private func message(_ id: String, orion: Bool, _ text: String = "x", replyTo: String? = nil) -> StreamMessage {
        StreamMessage(id: id, authorName: orion ? "Orion" : "Me", isOrion: orion, text: text, attachments: [],
                      createdAt: Date(timeIntervalSince1970: 0), replyToID: replyTo, delivery: "sent", taskID: nil)
    }
    private func star(_ source: String, _ status: StreamStar.Status) -> StreamStar {
        StreamStar(id: "s-\(source)", sourceMessageID: source, title: "t", status: status, constellation: nil,
                   createdAt: Date(timeIntervalSince1970: 0), followupMessageIDs: [])
    }

    @Test func trackerWaitsForTheRequestThenReportsWorking() {
        var t = WalyReplyTracker(knownMessageIDs: ["old"])
        do { let result = t.update(messages: [message("old", orion: false)], stars: []).isEmpty; #expect(result) }
        do { let result = t.update(messages: [message("old", orion: false), message("me", orion: false)], stars: []) == [.state(.working)]; #expect(result) }
        do { let result = t.update(messages: [message("old", orion: false), message("me", orion: false)], stars: [star("me", .working)]).isEmpty; #expect(result) }
    }

    @Test func trackerTurnsAQuestionIntoNeedsYou() {
        var t = WalyReplyTracker(knownMessageIDs: [])
        _ = t.update(messages: [message("me", orion: false)], stars: [])
        let events = t.update(messages: [message("me", orion: false), message("a", orion: true, "Which colour?", replyTo: "me")],
                              stars: [star("me", .needs_you)])
        #expect(events == [.say(WalyReply(text: "Which colour?", style: .bubble)), .state(.needsYou)])
    }

    @Test func trackerFinishesWithAPillOnce() {
        var t = WalyReplyTracker(knownMessageIDs: [])
        _ = t.update(messages: [message("me", orion: false)], stars: [])
        let msgs = [message("me", orion: false), message("a", orion: true, "Done. Hero is bigger.")]
        do { let result = t.update(messages: msgs, stars: [star("me", .done)]) == [.say(WalyReply(text: "Done.", style: .pill)), .state(.done)]; #expect(result) }
        do { let result = t.update(messages: msgs, stars: [star("me", .done)]).isEmpty; #expect(result) }
    }

    @Test func trackerKeepsWorkingAfterAnAcknowledgement() {
        var t = WalyReplyTracker(knownMessageIDs: [])
        _ = t.update(messages: [message("me", orion: false)], stars: [star("me", .working)])
        let events = t.update(messages: [message("me", orion: false), message("a", orion: true, "On it.")], stars: [star("me", .working)])
        #expect(events == [.say(WalyReply(text: "On it.", style: .pill))])
        let finished = t.update(messages: [message("me", orion: false), message("a", orion: true, "On it.")], stars: [star("me", .done)])
        #expect(finished == [.state(.done)])
    }

    @Test func trackerDoneWithoutAMessageSaysDone() {
        var t = WalyReplyTracker(knownMessageIDs: [])
        _ = t.update(messages: [message("me", orion: false)], stars: [star("me", .working)])
        do { let result = t.update(messages: [message("me", orion: false)], stars: [star("me", .done)]) == [.say(.pill("Done")), .state(.done)]; #expect(result) }
    }

    @Test func trackerReportsStuck() {
        var t = WalyReplyTracker(knownMessageIDs: [])
        _ = t.update(messages: [message("me", orion: false)], stars: [star("me", .working)])
        do { let result = t.update(messages: [message("me", orion: false)], stars: [star("me", .stuck)]) == [.say(.pill("I got stuck. Tap ⌥ to tell me more")), .state(.stuck)]; #expect(result) }
    }

    @Test func trackerKeepsTrackingAnAcknowledgementWhileBusy() {
        var t = WalyReplyTracker(knownMessageIDs: [])
        _ = t.update(messages: [message("me", orion: false)], stars: [])
        let msgs = [message("me", orion: false), message("a", orion: true, "On it.")]
        do { let r = t.update(messages: msgs, stars: [], busy: true); #expect(r == [.say(.pill("On it."))]) }
        do { let r = t.update(messages: msgs, stars: [star("me", .working)], busy: true); #expect(r.isEmpty) }
        do { let r = t.update(messages: msgs, stars: [star("me", .done)]); #expect(r == [.state(.done)]) }
    }

    @Test func trackerFinishesWhenBusyEndsWithoutAStar() {
        var t = WalyReplyTracker(knownMessageIDs: [])
        _ = t.update(messages: [message("me", orion: false)], stars: [])
        let msgs = [message("me", orion: false), message("a", orion: true, "On it.")]
        do { let r = t.update(messages: msgs, stars: [], busy: true); #expect(r == [.say(.pill("On it."))]) }
        do { let r = t.update(messages: msgs, stars: [], busy: false); #expect(r == [.state(.done)]) }
    }

    @Test func trackerReportsWorkingAgainAfterNeedsYou() {
        var t = WalyReplyTracker(knownMessageIDs: [])
        _ = t.update(messages: [message("me", orion: false)], stars: [])
        let msgs = [message("me", orion: false), message("a", orion: true, "Which colour?", replyTo: "me")]
        do { let r = t.update(messages: msgs, stars: [star("me", .needs_you)]); #expect(r == [.say(WalyReply(text: "Which colour?", style: .bubble)), .state(.needsYou)]) }
        do { let r = t.update(messages: msgs, stars: [star("me", .working)]); #expect(r == [.state(.working)]) }
    }

    @Test func explainingTheRepoIsItsOwnIntent() {
        for spoken in ["Understand the repo.", "Explain this repo", "Can you explain the codebase?", "What is this repo?",
                       "Walk me through the code", "Tell me about this project", "Inspect the repository"] {
            #expect(WalyIntent.explainsRepository(spoken), "\(spoken)")
        }
        #expect(!WalyIntent.explainsRepository("Understand this repo, then start the development server."))
        #expect(!WalyIntent.explainsRepository("Make the button blue"))
        #expect(!WalyIntent.explainsRepository("What is a dev server?"))
    }

    @Test func explanationKeepsOnlyTheAnswer() {
        let reply = "I’ll read the repository first.\n\nThis is a habit tracker built with React and Vite. Run it with npm run dev."
        #expect(WalyExplanation.text(from: reply) == "This is a habit tracker built with React and Vite. Run it with npm run dev.")
        #expect(WalyExplanation.text(from: "Just one paragraph.") == "Just one paragraph.")
        #expect(WalyExplanation.text(from: "I’ll look.") == "I’ll look.")
        #expect((WalyExplanation.text(from: String(repeating: "word ", count: 300))?.count ?? 0) <= 521)
        #expect(WalyExplanation.text(from: nil) == nil)
    }
}
