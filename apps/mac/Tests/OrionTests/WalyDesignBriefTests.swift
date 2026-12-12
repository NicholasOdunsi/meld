import Testing
@testable import Orion

@MainActor
struct WalyDesignBriefTests {
    @Test func aDesignAskedFromTheDocumentsCarriesTheDoc() {
        let brief = WalyDesign.brief("Design the onboarding flow based on the documents",
                                     docTitle: "Fintech Onboarding Plan",
                                     docText: "1. Verify phone\n2. Upload ID\n3. Fund account",
                                     docsFocused: false)
        #expect(brief.hasPrefix("Design the onboarding flow based on the documents"))
        #expect(brief.contains("Fintech Onboarding Plan"))
        #expect(brief.contains("Upload ID"))
    }

    @Test func anUnrelatedDesignLeavesTheDocOut() {
        let brief = WalyDesign.brief("Design a settings screen", docTitle: "Hiring",
                                     docText: "Interview loop", docsFocused: false)
        #expect(brief == "Design a settings screen")
    }

    @Test func workingInDocsCountsAsPointingAtIt() {
        let brief = WalyDesign.brief("Design this", docTitle: "Plan", docText: "Step one", docsFocused: true)
        #expect(brief.contains("Step one"))
    }

    @Test func aLongDocIsCutToFitTheLimit() {
        let brief = WalyDesign.brief("Design from the doc", docTitle: "Long",
                                     docText: String(repeating: "word ", count: 2_000), docsFocused: false)
        #expect(brief.count <= 4_000)
        #expect(brief.contains("Long"))
    }
}
