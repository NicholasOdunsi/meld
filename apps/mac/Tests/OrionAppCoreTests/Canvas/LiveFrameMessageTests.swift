import Foundation
import Testing
@testable import OrionAppCore

struct LiveFrameMessageTests {
    @Test func eachTypeDecodes() {
        #expect(LiveFrameMessage(body: ["source": "orion-frame", "type": "ready"]) == .ready)
        #expect(LiveFrameMessage(body: ["source": "orion-frame", "type": "deselected"]) == .deselected)
        #expect(LiveFrameMessage(body: ["source": "orion-frame", "type": "stuck"]) == .stuck)
        #expect(LiveFrameMessage(body: ["source": "orion-frame", "type": "escape"]) == .escape)
        #expect(LiveFrameMessage(body: ["source": "orion-frame", "type": "error", "message": "boom"]) == .error("boom"))
        #expect(LiveFrameMessage(body: ["source": "orion-frame", "type": "goto", "screenKey": "settings"]) == .goto("settings"))
        #expect(LiveFrameMessage(body: ["source": "orion-frame", "type": "history", "direction": "undo"]) == .history(undo: true))
        #expect(LiveFrameMessage(body: ["source": "orion-frame", "type": "history", "direction": "redo"]) == .history(undo: false))

        let picked: [String: Any] = ["source": "orion-frame", "type": "picked", "epoch": 1, "src": "a.tsx:0:10", "label": "Hi"]
        #expect(LiveFrameMessage(body: picked) == .picked(src: "a.tsx:0:10", label: "Hi", epoch: 1))
        var withComputed = picked
        withComputed["computed"] = Self.computed
        #expect(LiveFrameMessage(body: withComputed) == .picked(src: "a.tsx:0:10", label: "Hi", epoch: 1, computed: LiveComputed(
            fontFamily: "Inter", fontSize: "16px", fontWeight: "400", color: "rgb(0, 0, 0)",
            backgroundColor: "rgb(255, 255, 255)", width: "100px", height: "40px", padding: "8px",
            gap: "4px", borderRadius: "6px", display: "flex")))
    }

    @Test func wrongSourceIsNil() {
        #expect(LiveFrameMessage(body: ["source": "orion-host", "type": "ready"]) == nil)
        #expect(LiveFrameMessage(body: ["source": "other", "type": "ready"]) == nil)
        #expect(LiveFrameMessage(body: ["type": "ready"]) == nil)
        #expect(LiveFrameMessage(body: "ready") == nil)
        #expect(LiveFrameMessage(body: ["source": "orion-frame", "type": "ready", "extra": 1]) == nil)
        #expect(LiveFrameMessage(body: ["source": "orion-frame", "type": "goto", "screenKey": "Bad/Key"]) == nil)
        #expect(LiveFrameMessage(body: ["source": "orion-frame", "type": "error", "message": String(repeating: "x", count: 501)]) == nil)
        #expect(LiveFrameMessage(body: ["source": "orion-frame", "type": "picked", "epoch": -1, "src": "a:0:1", "label": "Hi"]) == nil)
        var computed = Self.computed
        computed["fontFamily"] = String(repeating: "x", count: 121)
        #expect(LiveFrameMessage(body: [
            "source": "orion-frame", "type": "picked", "epoch": 1, "src": "a:0:1", "label": "Hi", "computed": computed,
        ]) == nil)
    }

    @Test func oversizeLabelIsNil() {
        let over = String(repeating: "a", count: 101)
        #expect(LiveFrameMessage(body: ["source": "orion-frame", "type": "picked", "epoch": 1, "src": "a:0:1", "label": over]) == nil)
        let limit = String(repeating: "b", count: 100)
        #expect(LiveFrameMessage(body: ["source": "orion-frame", "type": "picked", "epoch": 2, "src": "a:0:1", "label": limit])
            == .picked(src: "a:0:1", label: limit, epoch: 2))
    }

    private static let computed: [String: String] = [
        "fontFamily": "Inter", "fontSize": "16px", "fontWeight": "400", "color": "rgb(0, 0, 0)",
        "backgroundColor": "rgb(255, 255, 255)", "width": "100px", "height": "40px", "padding": "8px",
        "gap": "4px", "borderRadius": "6px", "display": "flex",
    ]
}

struct LiveResultsTests {
    @Test func openParsesOkAndError() {
        let ok = """
        {"status":"ok","session":"abc","document":"<html></html>","kind":"react","files":{"App.tsx":"export {}"},"entry":"App.tsx","editable":true}
        """
        #expect(LiveOpenResult.parse(ok) == .ok(
            session: "abc", document: "<html></html>", kind: "react",
            files: ["App.tsx": "export {}"], entry: "App.tsx", editable: true))
        #expect(LiveOpenResult.parse(#"{"status":"error","message":"This screen could not be loaded."}"#)
            == .error("This screen could not be loaded."))
        #expect(LiveOpenResult.parse("{") == .error("Something went wrong. Try again."))
    }

    @Test func inspectParsesOkAndError() {
        let ok = """
        {"status":"ok","fields":{"text":{"editable":true,"value":"Hi","runs":["Hi","there"]}},"label":"Button"}
        """
        #expect(LiveInspectResult.parse(ok) == .ok(
            fields: ["text": FieldState(editable: true, value: "Hi", runs: ["Hi", "there"])], label: "Button"))
        #expect(LiveInspectResult.parse(#"{"status":"ok","fields":null,"label":"Box"}"#) == .ok(fields: nil, label: "Box"))
        #expect(LiveInspectResult.parse(#"{"status":"ok","fields":null,"label":"Photo","tag":"img"}"#)
            == .ok(fields: nil, label: "Photo", tag: "img"))
        #expect(LiveInspectResult.parse(#"{"status":"error","message":"This screen isn't open any more."}"#)
            == .error("This screen isn't open any more."))
    }

    @Test func tweakParsesOkAndError() {
        let ok = """
        {"status":"ok","document":"<html>Hello</html>","src":"App.tsx:1:4","canUndo":true,"canRedo":false}
        """
        #expect(LiveTweakResult.parse(ok) == .ok(document: "<html>Hello</html>", src: "App.tsx:1:4", canUndo: true, canRedo: false))
        #expect(LiveTweakResult.parse(#"{"status":"ok","document":"<html></html>","src":null,"canUndo":false,"canRedo":true}"#)
            == .ok(document: "<html></html>", src: nil, canUndo: false, canRedo: true))
        #expect(LiveTweakResult.parse(#"{"status":"blocked","reason":"not-literal"}"#) == .blocked("not-literal"))
        #expect(LiveTweakResult.parse(#"{"status":"blocked","reason":"not-found"}"#) == .blocked("not-found"))
        #expect(LiveTweakResult.parse(#"{"status":"error","message":"This screen isn't open any more."}"#)
            == .error("This screen isn't open any more."))
    }

    @Test func codeParsesOkAndError() {
        #expect(LiveCodeResult.parse(#"{"status":"ok","document":"<html></html>"}"#) == .ok(document: "<html></html>"))
        #expect(LiveCodeResult.parse(#"{"status":"compile-error","errors":["bad"]}"#) == .compileError(["bad"]))
        #expect(LiveCodeResult.parse(#"{"status":"error","message":"This screen can't be edited."}"#)
            == .error("This screen can't be edited."))
    }

    @Test func closeParsesOkAndError() {
        #expect(LiveCloseResult.parse(#"{"status":"saved","versionId":"v1"}"#) == .saved(versionID: "v1"))
        #expect(LiveCloseResult.parse(#"{"status":"unchanged"}"#) == .unchanged)
        #expect(LiveCloseResult.parse(#"{"status":"conflict"}"#) == .conflict)
        #expect(LiveCloseResult.parse(#"{"status":"error","message":"Not saved yet."}"#) == .error("Not saved yet."))
    }

    @Test func pasteParsesOkAndError() {
        #expect(LivePasteResult.parse(#"{"status":"created","boardScreenId":"ds-abc","width":390,"height":844}"#)
            == .created(boardScreenID: "ds-abc", width: 390, height: 844))
        #expect(LivePasteResult.parse(#"{"status":"error","message":"Couldn't create that screen. Try again."}"#)
            == .error("Couldn't create that screen. Try again."))
    }
}
