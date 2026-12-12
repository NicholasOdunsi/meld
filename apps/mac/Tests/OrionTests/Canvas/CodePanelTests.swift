import AppKit
import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct CodePanelTests {
    @Test func typingThenPauseSendsOneSetCode() async throws {
        let engine = FakeLiveEngine()
        let session = await opened(engine)
        let model = CodePanelModel(session: session)
        model.noteTyping(path: "App.tsx", text: "const a = 1")
        try await Task.sleep(for: .milliseconds(200))
        model.noteTyping(path: "App.tsx", text: "const a = 12")
        try await Task.sleep(for: .milliseconds(200))
        #expect(engine.setCodes.isEmpty)
        try await Task.sleep(for: .milliseconds(700))
        #expect(engine.setCodes.count == 1)
        #expect(engine.setSessions == ["abc"])
        #expect(engine.setCodes.first == ["App.tsx": "const a = 12"])
        #expect(session.document == "<html>ok</html>")
        #expect(session.loadID == 2)
    }

    @Test func compileErrorKeepsTheDocument() async throws {
        let engine = FakeLiveEngine()
        engine.codeResult = .compileError(["Unexpected token\nMissing brace", "Extra paren", "Fourth line"])
        let session = await opened(engine)
        session.receive(.picked(src: "App.tsx:0:2", label: "Heading", epoch: 1))
        await session.settled()
        let document = session.document
        let loadID = session.loadID
        let model = CodePanelModel(session: session)
        model.noteTyping(path: "App.tsx", text: "const :")
        await waitUntil { model.problem != nil }
        #expect(engine.setCodes.count == 1)
        #expect(session.document == document)
        #expect(session.loadID == loadID)
        #expect(session.picked != nil)
        #expect(model.problem == "Can't run this yet:\nUnexpected token\nMissing brace\nExtra paren")
    }

    @Test func setCodeOkReplacesTheDocumentAndClearsThePick() async {
        let engine = FakeLiveEngine()
        let session = await opened(engine)
        session.receive(.picked(src: "App.tsx:0:2", label: "Heading", epoch: 1))
        await session.settled()
        let result = await session.setCode(["App.tsx": "const a = 1"])
        #expect(result == .ok(document: "<html>ok</html>"))
        #expect(session.document == "<html>ok</html>")
        #expect(session.files == ["App.tsx": "const a = 1"])
        #expect(session.loadID == 2)
        #expect(session.picked == nil)
        #expect(session.fields == nil)
    }

    @Test func setCodeErrorKeepsTheDocument() async {
        let engine = FakeLiveEngine()
        engine.codeResult = .error("This screen isn't open any more.")
        let session = await opened(engine)
        let document = session.document
        let result = await session.setCode(["App.tsx": "const a = 1"])
        #expect(result == .error("This screen isn't open any more."))
        #expect(session.document == document)
        #expect(session.files == ["App.tsx": "Hi"])
        #expect(session.loadID == 1)
    }

    @Test func entryFileIsTheFirstTab() async {
        let engine = FakeLiveEngine()
        engine.opened = .ok(
            session: "abc", document: "<html>Hi</html>", kind: "react",
            files: ["z.ts": "z", "App.tsx": "a", "m.css": "c"], entry: "App.tsx", editable: true)
        let session = await opened(engine)
        let model = CodePanelModel(session: session)
        #expect(session.entry == "App.tsx")
        #expect(model.paths == ["App.tsx", "m.css", "z.ts"])
        #expect(model.showsTabs)
        #expect(model.currentPath == "App.tsx")
    }

    @Test func oneFileHasNoTabs() async {
        let engine = FakeLiveEngine()
        let session = await opened(engine)
        let model = CodePanelModel(session: session)
        #expect(model.showsTabs == false)
        #expect(model.paths == ["App.tsx"])
    }

    @Test func editSendsEveryFile() async throws {
        let engine = FakeLiveEngine()
        engine.opened = .ok(
            session: "abc", document: "<html>Hi</html>", kind: "react",
            files: ["App.tsx": "a", "theme.css": "b"], entry: "App.tsx", editable: true)
        let session = await opened(engine)
        let model = CodePanelModel(session: session)
        model.noteTyping(path: "theme.css", text: "body{}")
        await waitUntil { !engine.setCodes.isEmpty }
        #expect(engine.setCodes.count == 1)
        #expect(engine.setCodes.first?["App.tsx"] == "a")
        #expect(engine.setCodes.first?["theme.css"] == "body{}")
        #expect(model.text(for: "App.tsx") == "a")
    }

    @Test func readOnlyScreenDoesNotSend() async throws {
        let engine = FakeLiveEngine()
        engine.opened = .ok(
            session: "abc", document: "<html>Hi</html>", kind: "html",
            files: ["page.html": "<p>Hi</p>"], entry: "page.html", editable: false)
        let session = await opened(engine)
        let model = CodePanelModel(session: session)
        model.noteTyping(path: "page.html", text: "<p>No</p>")
        try await Task.sleep(for: .milliseconds(900))
        #expect(engine.setCodes.isEmpty)
        #expect(session.document == "<html>Hi</html>")
    }

    @Test func suggestedDownloadNameUsesTheEntryFile() {
        #expect(CodePanelModel.suggestedName(entry: "src/App.tsx", kind: "react") == "App.tsx")
        #expect(CodePanelModel.suggestedName(entry: "ui/page.html", kind: "html") == "page.html")
        #expect(CodePanelModel.suggestedName(entry: "", kind: "react") == "screen.tsx")
        #expect(CodePanelModel.suggestedName(entry: "", kind: "html") == "screen.html")
        #expect(CodePanelModel.suggestedName(entry: "App", kind: "react") == "App.tsx")
    }

    @Test func downloadNoticeIsOnlyForSeveralFiles() {
        #expect(CodePanelModel.downloadNotice(fileCount: 1) == nil)
        #expect(CodePanelModel.downloadNotice(fileCount: 2) == "Downloaded the main file.")
    }

    @Test func copyPutsTheCurrentFileOnThePasteboard() async {
        let engine = FakeLiveEngine()
        engine.opened = .ok(
            session: "abc", document: "<html>Hi</html>", kind: "react",
            files: ["App.tsx": "one", "extra.ts": "two"], entry: "App.tsx", editable: true)
        let session = await opened(engine)
        let model = CodePanelModel(session: session)
        model.select("extra.ts")
        let board = NSPasteboard(name: NSPasteboard.Name("CodePanelTests.copy.\(UUID().uuidString)"))
        model.copy(to: board)
        #expect(board.string(forType: .string) == "two")
        #expect(model.pill == "Copied")
    }

    private func opened(_ engine: FakeLiveEngine) async -> LiveScreenSession {
        let session = LiveScreenSession(
            elementID: "frame-1", roomID: "room", boardScreenID: "screen", boardHTML: "<p>Hi</p>", engine: engine)
        await session.open()
        return session
    }

    @MainActor
    final class FakeLiveEngine: LiveEngine {
        var opened = LiveOpenResult.ok(
            session: "abc", document: "<html>Hi</html>", kind: "react",
            files: ["App.tsx": "Hi"], entry: "App.tsx", editable: true)
        var inspected = LiveInspectResult.ok(fields: ["text": FieldState(editable: true, value: "Hi")], label: "Hi")
        var tweaked = LiveTweakResult.ok(document: "<html>Hello</html>", src: "App.tsx:4:9", canUndo: true, canRedo: false)
        var codeResult = LiveCodeResult.ok(document: "<html>ok</html>")
        var inspectedSources: [String] = []
        var tweakSources: [String] = []
        var closes: [String] = []
        var setCodes: [[String: String]] = []
        var setSessions: [String] = []

        func liveOpen(roomID: String, boardScreenID: String, boardHTML: String?) async -> LiveOpenResult { opened }

        func liveInspect(session: String, src: String) async -> LiveInspectResult {
            inspectedSources.append(src)
            return inspected
        }

        func liveTweak(session: String, src: String, field: String, value: String, index: Int?) async -> LiveTweakResult {
            tweakSources.append(src)
            return tweaked
        }

        func liveHistory(session: String, undo: Bool, src: String?) async -> LiveTweakResult { tweaked }

        func liveSetCode(session: String, files: [String: String]) async -> LiveCodeResult {
            setSessions.append(session)
            setCodes.append(files)
            return codeResult
        }

        func liveClose(session: String) async -> LiveCloseResult {
            closes.append(session)
            return .unchanged
        }

        func livePaste(roomID: String, name: String, code: String, formFactor: String) async -> LivePasteResult {
            .error("Couldn't create that screen. Try again.")
        }
    }
}

/// Waits for the typing pause to send, up to 5 s. A fixed sleep failed on the busy
/// release build machine, where the pause can take longer than it does here.
@MainActor
private func waitUntil(_ condition: () -> Bool) async {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition(), ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(50))
    }
}
