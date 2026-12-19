import Testing
@testable import Orion

@MainActor
struct WalyRequestKindTests {
    @Test func onlyAClearWriteADocRequestIsANewDocument() {
        #expect(WalyDesign.wantsDocument("first give me a doc explaining the app"))
        #expect(WalyDesign.wantsDocument("write a PRD for the picnic app"))
        // Edits of the open doc stay the planner's or chooser's call.
        #expect(!WalyDesign.wantsDocument("update the document and call the app Orion"))
        // Flows that read the doc stay flows.
        #expect(!WalyDesign.wantsDocument("design the onboarding flow based on the plan"))
        #expect(!WalyDesign.wantsDocument("design screens based on these documents"))
        #expect(!WalyDesign.wantsDocument("add a notes field to the form"))
        #expect(!WalyDesign.wantsDocument("write a doc, then design the screens"))
    }

    @Test func darkAndDarkerAreBothFullRestyles() {
        #expect(WalyDesign.isBroadRestyle("make it dark"))
        #expect(WalyDesign.isBroadRestyle("make it darker"))
        #expect(WalyDesign.isBroadRestyle("use a dark theme"))
        #expect(!WalyDesign.isBroadRestyle("make the button blue"))
    }

    @Test func onlyScreenChoicesBuildScreens() {
        #expect(WalyActionChoice.createFlow(title: nil, confirm: false).buildsScreens)
        #expect(WalyActionChoice.variations(title: nil, count: 3, confirm: false).buildsScreens)
        #expect(!WalyActionChoice.document(edit: true, confirm: false).buildsScreens)
    }
}

@MainActor
struct WalyDocumentWordsTests {
    @Test func screenWordsKeepARequestAsScreenWork() {
        #expect(!WalyDesign.wantsDocument("make the docs page for the API"))
        #expect(!WalyDesign.wantsDocument("create a documents screen"))
        #expect(!WalyDesign.wantsDocument("write the spec for the footer links"))
        #expect(WalyDesign.wantsDocument("write a spec for the checkout"))
    }
}
