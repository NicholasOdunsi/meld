import Testing
@testable import Orion

@MainActor
struct SiteFlowSessionTests {
    @Test func theFirstFlowIsLiveUntilAnotherIsPlayed() {
        let session = SiteFlowSession()
        #expect(session.liveFlowID(starID: "S", siteFlowIDs: ["A", "b"]) == "a")
        session.markPlayed(flowID: "B", starID: "s")
        #expect(session.liveFlowID(starID: "S", siteFlowIDs: ["a", "b"]) == "b")
        // After Refresh map the played flow may be gone: fall back to the first.
        #expect(session.liveFlowID(starID: "s", siteFlowIDs: ["c"]) == "c")
        #expect(session.liveFlowID(starID: "s", siteFlowIDs: []) == nil)
    }

    @Test func theLivePathMapsToARoute() {
        let session = SiteFlowSession()
        #expect(session.currentRoute(starID: "s", routes: ["/"]) == nil)
        session.notePath("/products/kettle", starID: "S")
        #expect(session.path(starID: "s") == "/products/kettle")
        #expect(session.currentRoute(starID: "s", routes: ["/", "/products/[id]"]) == "/products/[id]")
        #expect(session.currentRoute(starID: "s", routes: ["/"]) == nil)
    }
}
