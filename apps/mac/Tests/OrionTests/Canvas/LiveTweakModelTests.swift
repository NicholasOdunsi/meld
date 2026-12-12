import OrionAppCore
import Testing
@testable import Orion

struct LiveTweakModelTests {
    /// Every field the page can edit, with nothing written in the source: the values come from what it drew.
    private static let allEditable: [String: FieldState] = Dictionary(uniqueKeysWithValues: [
        "color", "backgroundColor", "fontSize", "fontWeight", "fontFamily", "padding", "gap", "borderRadius", "width", "height",
    ].map { ($0, FieldState(editable: true, value: nil)) })

    private static func fields(text: String?) -> [String: FieldState] {
        var fields = allEditable
        fields["text"] = FieldState(editable: text != nil, value: text)
        return fields
    }

    @Test func plainTextShowsContentTypographyAndColourFilledFromWhatThePageDrew() {
        let drawn = LiveComputed(
            fontFamily: "Inter, ui-sans-serif, system-ui, sans-serif", fontSize: "17", fontWeight: "500",
            color: "rgb(229, 231, 235)", backgroundColor: "rgba(0, 0, 0, 0)", width: "264", height: "24",
            padding: "0", gap: "0", borderRadius: "0", display: "inline")
        let model = LiveTweakModel(fields: Self.fields(text: "Write the landing copy"), computed: drawn, tag: "span")
        #expect(model.kind == .text)
        #expect(model.texts == [.init(index: 0, value: "Write the landing copy")])
        #expect(model.font == .init(key: "sans", name: "Inter"))
        #expect(model.fontSize == 17)
        #expect(model.fontWeight == "500")
        #expect(model.color == "#e5e7eb")
        // Plain words: no box controls.
        #expect(model.showsLayout == false)
        #expect(model.showsFill == false)
        #expect(model.showsRadius == false)
    }

    @Test func aFilledButtonIsTextAndABox() {
        let drawn = LiveComputed(
            fontFamily: "system-ui, sans-serif", fontSize: "16", fontWeight: "600", color: "rgb(255, 255, 255)",
            backgroundColor: "rgb(79, 130, 238)", width: "480", height: "48", padding: "12", gap: "8",
            borderRadius: "10", display: "flex")
        let model = LiveTweakModel(fields: Self.fields(text: "Publish"), computed: drawn, tag: "button")
        #expect(model.kind == .text)
        #expect(model.font == .init(key: "sans", name: nil))
        #expect(model.fill == .some("#4f82ee"))
        #expect(model.width == 480)
        #expect(model.height == 48)
        #expect(model.padding == 12)
        #expect(model.gap == 8)
        #expect(model.radius == 10)
    }

    @Test func aBoxShowsLayoutFillAndRadiusButNoTypeControls() {
        let drawn = LiveComputed(
            fontFamily: "Inter", fontSize: "16", fontWeight: "400", color: "rgb(0, 0, 0)",
            backgroundColor: "rgb(28, 29, 34)", width: "480", height: "64.5", padding: "16", gap: "12",
            borderRadius: "12", display: "block")
        let model = LiveTweakModel(fields: Self.fields(text: nil), computed: drawn, tag: "li")
        #expect(model.kind == .box)
        #expect(model.showsContent == false)
        #expect(model.showsTypography == false)
        #expect(model.showsColor == false)
        #expect(model.width == 480)
        #expect(model.height == 64.5)
        #expect(model.padding == 16)
        // Gap only matters for flex and grid.
        #expect(model.gap == nil)
        #expect(model.fill == .some("#1c1d22"))
        #expect(model.radius == 12)
    }

    @Test func aBoxWithNoBackgroundShowsFillAsNone() {
        let drawn = LiveComputed(backgroundColor: "rgba(0, 0, 0, 0)", width: "100", height: "100", padding: "0",
                                 gap: "4", borderRadius: "0", display: "grid")
        let model = LiveTweakModel(fields: Self.fields(text: nil), computed: drawn, tag: "div")
        #expect(model.fill == .some(nil))
        #expect(model.gap == 4)
    }

    @Test func anImageGetsSizeAndRadiusOnly() {
        let drawn = LiveComputed(fontSize: "16", color: "rgb(0, 0, 0)", backgroundColor: "rgb(255, 255, 255)",
                                 width: "320", height: "200", padding: "4", gap: "0", borderRadius: "8", display: "block")
        let model = LiveTweakModel(fields: Self.fields(text: nil), computed: drawn, tag: "img")
        #expect(model.kind == .image)
        #expect(model.width == 320)
        #expect(model.height == 200)
        #expect(model.radius == 8)
        #expect(model.padding == nil)
        #expect(model.showsFill == false)
        #expect(model.showsTypography == false)
    }

    @Test func fieldsWithNoEditPathOrNoValueAreLeftOut() {
        var fields = Self.fields(text: "Total")
        fields["fontSize"] = FieldState(editable: false, value: "16")
        fields["text"] = FieldState(editable: false, value: "Total")
        // No computed values (an older page): only what the source writes shows.
        fields["fontWeight"] = FieldState(editable: true, value: "bold")
        fields["color"] = FieldState(editable: true, value: "#111")
        let model = LiveTweakModel(fields: fields, computed: nil, tag: nil)
        #expect(model.kind == .text)
        #expect(model.texts.isEmpty)
        #expect(model.fontSize == nil)
        #expect(model.fontWeight == nil)
        #expect(model.font == nil)
        #expect(model.color == "#111111")
        #expect(model.showsLayout == false)
    }

    @Test func textRunsBecomeSeparateFields() {
        var fields = Self.fields(text: "Ride")
        fields["text"] = FieldState(editable: true, value: "Ride", runs: ["Ride", "Further", "Limits"])
        let model = LiveTweakModel(fields: fields, computed: nil, tag: "h1")
        #expect(model.texts.map(\.value) == ["Ride", "Further", "Limits"])
        #expect(model.texts.map(\.index) == [0, 1, 2])
    }

    @Test func nothingReadableIsEmpty() {
        #expect(LiveTweakModel(fields: nil, computed: nil, tag: nil).isEmpty)
    }

    @Test func tagLabelsReadAsPlainNames() {
        #expect(LiveTweakModel.displayName(label: "li", tag: "li") == "List item")
        #expect(LiveTweakModel.displayName(label: "div", tag: "div") == "Box")
        #expect(LiveTweakModel.displayName(label: "img", tag: nil) == "Image")
        #expect(LiveTweakModel.displayName(label: "Card", tag: "Card") == "Card")
        #expect(LiveTweakModel.displayName(label: "Publish", tag: "button") == "Publish")
        #expect(LiveTweakModel.displayName(label: "span", tag: "button") == "span")
    }

    @Test func valueHelpers() {
        #expect(LiveTweakModel.hex(fromCSS: "rgb(255, 0, 128)") == "#ff0080")
        #expect(LiveTweakModel.hex(fromCSS: "rgba(10, 20, 30, 0.5)") == "#0a141e")
        #expect(LiveTweakModel.hex(fromCSS: "rgba(0, 0, 0, 0)") == nil)
        #expect(LiveTweakModel.hex(fromCSS: "#ABC") == "#aabbcc")
        #expect(LiveTweakModel.hex(fromCSS: "oklch(0.5 0.1 200)") == nil)
        #expect(LiveTweakModel.normalizedHex("#11223344") == "#112233")
        #expect(LiveTweakModel.normalizedHex("#11223300") == nil)
        #expect(LiveTweakModel.plainNumber("16px") == 16)
        #expect(LiveTweakModel.plainNumber("auto") == nil)
        #expect(LiveTweakModel.numberText(16) == "16")
        #expect(LiveTweakModel.numberText(12.5) == "12.5")
        #expect(LiveTweakModel.nearestWeight("650") == "600")
        #expect(LiveTweakModel.nearestWeight("bold") == nil)
        #expect(LiveTweakModel.font(forStack: "mono") == .init(key: "mono", name: nil))
        #expect(LiveTweakModel.font(forStack: "\"Roboto Mono\", monospace") == .init(key: "mono", name: "Roboto Mono"))
        #expect(LiveTweakModel.font(forStack: "Georgia, serif") == .init(key: "serif", name: "Georgia"))
    }
}
