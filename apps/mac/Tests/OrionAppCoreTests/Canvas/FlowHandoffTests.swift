import Foundation
import Testing
@testable import OrionAppCore

struct FlowHandoffTests {
    private let onboardingID = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
    private let picnicID = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"
    private let older = Date(timeIntervalSince1970: 10)
    private let newer = Date(timeIntervalSince1970: 20)

    private func flow(_ id: String, _ name: String, keys: [String], links: [(String, String)] = []) -> StreamFlow {
        StreamFlow(id: id, name: name, kind: .design, status: .ready, starID: nil, plan: FlowPlan(
            screens: keys.map { FlowPlan.Screen(key: $0, name: $0, role: .main, from: nil, purpose: nil, samplePath: nil) },
            links: links.map { FlowPlan.Link(from: $0.0, to: $0.1, label: "Go") }))
    }

    private func screen(_ id: String, _ key: String, at date: Date, links: [StreamScreenLink] = []) -> StreamScreen {
        StreamScreen(id: id, name: key, state: .built, versionID: "v", formFactor: "mobile",
                     createdAt: date, updating: false, screenKey: key, links: links)
    }

    private var onboarding: StreamFlow {
        flow(onboardingID, "Picnic Onboarding", keys: ["welcome", "done"], links: [("done", "home")])
    }

    private var picnic: StreamFlow {
        flow(picnicID, "Plan A Picnic", keys: ["home", "basket"])
    }

    private var screens: [StreamScreen] {
        [
            screen("W1", "welcome", at: older),
            screen("D2", "done", at: older, links: [.init(label: "Finish", targetKey: "home")]),
            screen("H3", "home", at: newer),
            screen("B4", "basket", at: newer),
        ]
    }

    @Test func aScreenBelongsToTheFlowWhosePlanListsIt() {
        let flows = [onboarding, picnic]
        #expect(FlowHandoff.owningFlow(of: "welcome", flows: flows, screens: screens)?.id == onboardingID)
        #expect(FlowHandoff.owningFlow(of: "home", flows: flows, screens: screens)?.id == picnicID)
        #expect(FlowHandoff.owningFlow(of: "missing", flows: flows, screens: screens) == nil)
        #expect(FlowHandoff.owningFlow(boardScreenID: "ds-h3", flows: flows, screens: screens)?.name == "Plan A Picnic")
    }

    @Test func whenTwoFlowsListAScreenTheOlderOneCreatedIt() {
        let also = flow(onboardingID, "Picnic Onboarding", keys: ["welcome", "home"])
        let flows = [picnic, also]
        #expect(FlowHandoff.owningFlow(of: "home", flows: flows, screens: screens)?.id == onboardingID)
        let sameAge = [
            screen("H3", "home", at: older),
            screen("W1", "welcome", at: older),
        ]
        let listedFirst = flow(picnicID, "Plan A Picnic", keys: ["home"])
        let listedSecond = flow(onboardingID, "Picnic Onboarding", keys: ["home"])
        #expect(FlowHandoff.owningFlow(of: "home", flows: [listedFirst, listedSecond], screens: sameAge)?.id == picnicID)
    }

    @Test func theHeaderPathNamesEachFlowPlayHasEntered() {
        let flows = [onboarding, picnic]
        let title = FlowHandoff.headerTitle(
            cardName: "Picnic Onboarding", boardScreenIDs: ["ds-w1", "ds-d2", "ds-h3"],
            flows: flows, screens: screens)
        #expect(title == "Picnic Onboarding › Plan A Picnic")
        #expect(FlowHandoff.headerTitle(cardName: "Picnic Onboarding", boardScreenIDs: ["ds-w1"], flows: flows, screens: screens)
                == "Picnic Onboarding")
    }

    @Test func aLongPathKeepsTheFlowPlayIsIn() {
        let names = ["Picnic Onboarding", "Pack the Basket", "Choose a Park", "Plan A Picnic"]
        let title = FlowHandoff.joined(names, limit: 28)
        #expect(title.count <= 28)
        #expect(title.hasSuffix("Plan A Picnic"))
        #expect(title.hasPrefix("…"))
    }

    @Test func playWholeAppStartsAtTheFlowNobodyLinksInto() {
        let entry = FlowHandoff.wholeAppEntry(flows: [picnic, onboarding], screens: screens)
        #expect(entry?.flowID == onboardingID)
        #expect(entry?.boardScreenID == "ds-w1")
    }

    @Test func twoUnlinkedFlowsTieBreakToTheOldest() {
        let pack = flow("cccccccc-cccc-cccc-cccc-cccccccccccc", "Packing", keys: ["pack"])
        let packScreen = screen("P9", "pack", at: newer)
        let entry = FlowHandoff.wholeAppEntry(flows: [pack, onboarding], screens: screens + [packScreen])
        #expect(entry?.flowID == onboardingID)
        #expect(entry?.boardScreenID == "ds-w1")
    }
}
