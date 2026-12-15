import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct LiveScreenSessionTests {
    @Test func openBecomesLiveWithTheDocument() async {
        let engine = FakeLiveEngine()
        let session = session(engine)
        await session.open()
        #expect(session.state == .live)
        #expect(session.document == "<html>Hi</html>")
    }

    @Test func pickedCallsInspectAndFillsFields() async {
        let engine = FakeLiveEngine()
        let session = session(engine)
        await session.open()
        session.receive(.picked(src: "App.tsx:0:2", label: "Heading", epoch: 1))
        await session.settled()
        #expect(engine.inspectedSources == ["App.tsx:0:2"])
        #expect(session.fields?["text"]?.editable == true)
        #expect(session.fields?["text"]?.value == "Hi")
    }

    @Test func pickKeepsWhatThePageDrewAndTheTag() async {
        let engine = FakeLiveEngine()
        engine.inspected = .ok(fields: ["width": FieldState(editable: true, value: nil)], label: "Photo", tag: "img")
        let session = session(engine)
        await session.open()
        let drawn = LiveComputed(fontSize: "16", width: "320", height: "200", borderRadius: "8", display: "block")
        session.receive(.picked(src: "App.tsx:0:2", label: "Photo", epoch: 1, computed: drawn))
        await session.settled()
        #expect(session.computed == drawn)
        #expect(session.tag == "img")
        // A pick without computed values (Waly's) of the same element keeps them; another element drops them.
        session.receive(.picked(src: "App.tsx:0:2", label: "Photo", epoch: 2))
        #expect(session.computed == drawn)
        session.receive(.picked(src: "App.tsx:3:5", label: "Other", epoch: 3))
        #expect(session.computed == nil)
        session.receive(.deselected)
        #expect(session.computed == nil)
        #expect(session.tag == nil)
    }

    @Test func tweakReplacesDocumentAndSetsCanUndo() async {
        let engine = FakeLiveEngine()
        let session = session(engine)
        await session.open()
        session.receive(.picked(src: "App.tsx:0:2", label: "Heading", epoch: 1))
        await session.settled()
        await session.tweak(field: "text", value: "Hello", index: nil)
        #expect(session.document == "<html>Hello</html>")
        #expect(session.canUndo)
        #expect(session.canRedo == false)
        // The tweak moves the element's byte range. The next edit must use that src.
        #expect(engine.tweakSources == ["App.tsx:0:2"])
        #expect(session.picked?.src == "App.tsx:4:9")
    }

    @Test func aBlockedTweakReturnsTheReasonWalyReads() async {
        let engine = FakeLiveEngine()
        engine.tweaked = .blocked("not-literal")
        let session = session(engine)
        await session.open()
        session.receive(.picked(src: "App.tsx:0:2", label: "Heading", epoch: 1))
        await session.settled()
        let result = await session.tweak(field: "color", value: "#ef4444", index: nil)
        #expect(result == .refused("This value comes from code, so Orion can't change it directly. Describe the change instead."))
    }

    @Test func tweakDropsTheSelectionWhenTheElementIsGone() async {
        let engine = FakeLiveEngine()
        engine.tweaked = .ok(document: "<html>gone</html>", src: nil, canUndo: true, canRedo: false)
        let session = session(engine)
        await session.open()
        session.receive(.picked(src: "App.tsx:0:2", label: "Heading", epoch: 1))
        await session.settled()
        await session.tweak(field: "text", value: "Hello", index: nil)
        #expect(session.document == "<html>gone</html>")
        #expect(session.picked == nil)
    }

    @Test func stuckMarksTheScreenStuck() async {
        let engine = FakeLiveEngine()
        let session = session(engine)
        await session.open()
        session.receive(.stuck)
        #expect(session.state == .stuck)
    }

    @Test func closeCallsLiveCloseOnce() async {
        let engine = FakeLiveEngine()
        let session = session(engine)
        await session.open()
        await session.close()
        await session.close()
        #expect(engine.closes == ["abc"])
    }

    @Test func gotoAsksTheHostOnlyWhileTheScreenIsInUse() async {
        let engine = FakeLiveEngine()
        let session = session(engine)
        var asked: [String] = []
        session.onGoto = { asked.append($0) }
        await session.open()
        session.receive(.goto("signup"))
        #expect(asked.isEmpty, "tweak mode picks elements; buttons don't navigate")
        session.usingIt = true
        session.receive(.goto("signup"))
        #expect(asked == ["signup"])
        await session.close()
        session.receive(.goto("home"))
        #expect(asked == ["signup"])
    }

    private func session(_ engine: FakeLiveEngine) -> LiveScreenSession {
        LiveScreenSession(elementID: "frame-1", roomID: "room", boardScreenID: "screen", boardHTML: "<p>Hi</p>", engine: engine)
    }
}

@MainActor
final class FakeLiveEngine: LiveEngine {
    var opened = LiveOpenResult.ok(
        session: "abc", document: "<html>Hi</html>", kind: "react",
        files: ["App.tsx": "Hi"], entry: "App.tsx", editable: true)
    var flow: LiveFlowReply?
    var flowRequests: [[LiveWarmTarget]] = []
    var editedSessions: [String] = []

    func liveOpenFlow(roomID: String, targets: [LiveWarmTarget]) async -> LiveFlowReply? {
        flowRequests.append(targets)
        await waitIfHeld("flow")
        return flow
    }

    var externalReply: LiveOpenResult?
    var runtime: LiveRuntime?
    var runtimeRequests = 0
    var externalRequests: [Bool] = []
    var documentlessRequests: [Bool] = []

    func liveRuntime() async -> LiveRuntime? {
        runtimeRequests += 1
        return runtime
    }

    func liveOpen(roomID: String, boardScreenID: String, boardHTML: String?, versionID: String?, urgent: Bool,
                  external: Bool, documentless: Bool) async -> LiveOpenResult {
        externalRequests.append(external)
        documentlessRequests.append(documentless)
        let result = await liveOpen(roomID: roomID, boardScreenID: boardScreenID, boardHTML: boardHTML)
        return external ? externalReply ?? result : result
    }

    var inspected = LiveInspectResult.ok(fields: ["text": FieldState(editable: true, value: "Hi")], label: "Hi")
    var tweaked = LiveTweakResult.ok(document: "<html>Hello</html>", src: "App.tsx:4:9", canUndo: true, canRedo: false)
    var inspectedSources: [String] = []
    var tweakSources: [String] = []
    var closes: [String] = []
    var openedScreens: [String] = []

    /// Board screen id → error message. Those screens fail to open; the rest use `opened`.
    var openErrors: [String: String] = [:]
    /// Opens of these screens wait until `release` is called with the id.
    var held: Set<String> = []
    var boosted: [String] = []
    var warmed: [[String]] = []
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]

    private func waitIfHeld(_ boardScreenID: String) async {
        if held.contains(boardScreenID) {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                waiting[boardScreenID, default: []].append(continuation)
            }
        }
    }

    func release(_ boardScreenID: String) {
        let pending = waiting.removeValue(forKey: boardScreenID) ?? []
        for item in pending { item.resume() }
    }

    func liveOpen(roomID: String, boardScreenID: String, boardHTML: String?) async -> LiveOpenResult {
        openedScreens.append(boardScreenID)
        await waitIfHeld(boardScreenID)
        if let message = openErrors[boardScreenID] { return .error(message) }
        return opened
    }

    func liveBoost(boardScreenID: String) async {
        boosted.append(boardScreenID)
    }

    func liveWarm(roomID: String, targets: [LiveWarmTarget]) async {
        warmed.append(targets.map(\.boardScreenID))
    }

    func liveInspect(session: String, src: String) async -> LiveInspectResult {
        editedSessions.append(session)
        inspectedSources.append(src)
        return inspected
    }

    func liveTweak(session: String, src: String, field: String, value: String, index: Int?) async -> LiveTweakResult {
        editedSessions.append(session)
        tweakSources.append(src)
        return tweaked
    }

    func liveHistory(session: String, undo: Bool, src: String?) async -> LiveTweakResult { tweaked }

    func liveSetCode(session: String, files: [String: String]) async -> LiveCodeResult { .ok(document: "<html></html>") }

    func liveClose(session: String) async -> LiveCloseResult {
        closes.append(session)
        return .unchanged
    }

    func livePaste(roomID: String, name: String, code: String, formFactor: String) async -> LivePasteResult {
        .error("Couldn't create that screen. Try again.")
    }
}
