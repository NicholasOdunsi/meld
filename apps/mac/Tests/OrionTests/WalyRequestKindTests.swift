import Foundation
import Testing
@testable import Orion
import OrionAppCore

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

    @Test func oneStepOfSeveralIsJudgedByItsOwnBrief() {
        let request = "make it dark and make the login title bigger"
        #expect(WalyDesign.requestType(request, brief: "Restyle Home as a dark screen.", stepScoped: true) == "edit_full")
        #expect(WalyDesign.requestType(request, brief: "Make the title bigger, keeping the dark theme.", stepScoped: true) == "edit_scoped")
        #expect(WalyDesign.requestType(request, brief: "Make the title bigger.", stepScoped: false) == "edit_full")
    }

    @Test func onlyScreenChoicesBuildScreens() {
        #expect(WalyActionChoice.createFlow(title: nil, confirm: false).buildsScreens)
        #expect(WalyActionChoice.variations(title: nil, count: 3, confirm: false).buildsScreens)
        #expect(!WalyActionChoice.document(edit: true, confirm: false).buildsScreens)
    }
}

@MainActor
struct WalyDocumentWordsTests {
    private static let contracts = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "../../../../packages/contracts/src")
        .standardizedFileURL

    private struct Phrases: Decodable {
        let document: [String]
        let screen: [String]
        let mixed: [String]
    }

    /// The same phrase list waly-request.test.ts runs against the web classifier.
    @Test func sharedPhrasesMatchTheWeb() throws {
        let data = try Data(contentsOf: Self.contracts.appending(path: "waly-document-phrases.json"))
        let phrases = try JSONDecoder().decode(Phrases.self, from: data)
        #expect(!phrases.document.isEmpty && !phrases.screen.isEmpty)
        for phrase in phrases.document {
            #expect(WalyDesign.wantsDocument(phrase), "\(phrase)")
        }
        for phrase in phrases.screen + phrases.mixed {
            #expect(!WalyDesign.wantsDocument(phrase), "\(phrase)")
        }
    }

    /// Fails when DOC_NOUN or BUILD_WORDS changes on one side only.
    @Test func wordListsMatchTheWeb() throws {
        let source = try String(
            contentsOf: Self.contracts.appending(path: "waly-request.ts"), encoding: .utf8)
        func list(_ name: String) -> String? {
            guard let match = source.firstMatch(of: try! Regex("const \(name) = String\\.raw`([^`]*)`")),
                  let body = match.output[1].substring else { return nil }
            return String(body)
        }
        #expect(list("DOC_NOUN") == WalyPlanReview.docNoun)
        #expect(list("BUILD_WORDS") == WalyPlanReview.buildWords)
    }
}
