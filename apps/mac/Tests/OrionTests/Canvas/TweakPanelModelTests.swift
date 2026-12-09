import OrionAppCore
import Testing
@testable import Orion

struct TweakPanelModelTests {
    @Test func fieldOrder() {
        let fields: [String: FieldState] = [
            "height": editable("40"),
            "text": editable("Sign in"),
            "fontFamily": editable("sans"),
            "padding": editable("8"),
            "color": editable("#111111"),
            "borderRadius": editable("6"),
            "fontWeight": editable("500"),
            "width": editable("120"),
            "backgroundColor": editable("#ffffff"),
            "gap": editable("4"),
            "fontSize": editable("16"),
        ]
        let model = TweakPanelModel(fields: fields, label: "Button · Sign in")
        #expect(model.label == "Button · Sign in")
        #expect(model.rows == [
            .text(index: 0, value: "Sign in"),
            .colour(field: "color", value: "#111111"),
            .colour(field: "backgroundColor", value: "#ffffff"),
            .number(field: "fontSize", value: "16", unit: "px"),
            .weight("500"),
            .family("sans"),
            .number(field: "padding", value: "8", unit: "px"),
            .number(field: "gap", value: "4", unit: "px"),
            .number(field: "borderRadius", value: "6", unit: "px"),
            .number(field: "width", value: "120", unit: "px"),
            .number(field: "height", value: "40", unit: "px"),
        ])
    }

    @Test func threeTextRunsBecomeThreeRows() {
        let text = FieldState(editable: true, value: "Ride", runs: ["Ride", "Further", "Limits"])
        let model = TweakPanelModel(fields: ["text": text], label: "Heading")
        #expect(model.rows == [
            .text(index: 0, value: "Ride"),
            .text(index: 1, value: "Further"),
            .text(index: 2, value: "Limits"),
        ])
    }

    @Test func nonEditableFieldIsReadOnly() {
        let model = TweakPanelModel(fields: [
            "text": FieldState(editable: false, value: "Total"),
            "color": FieldState(editable: true, value: "#000000"),
        ], label: "Total")
        #expect(model.rows == [
            .readOnly(field: "text"),
            .colour(field: "color", value: "#000000"),
        ])
    }

    @Test func nilFieldsAreEmpty() {
        let model = TweakPanelModel(fields: nil, label: "Button")
        #expect(model.label == "Button")
        #expect(model.rows.isEmpty)
    }

    private func editable(_ value: String) -> FieldState {
        FieldState(editable: true, value: value)
    }
}
