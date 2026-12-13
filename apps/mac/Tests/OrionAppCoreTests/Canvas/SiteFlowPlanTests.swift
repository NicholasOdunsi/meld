import Foundation
import Testing
@testable import OrionAppCore

struct SiteFlowPlanTests {
    private let good = #"""
    {"flows":[{"name":"Shopping","pages":[
      {"route":"/","samplePath":"/","name":"Home","role":"main","from":null},
      {"route":"/products/[id]","samplePath":"/products/gooseneck-kettle","name":"Product","role":"main","from":null},
      {"route":"/cart","name":"Cart","role":"main","from":null},
      {"route":"/cart/empty","samplePath":"/cart/empty","name":"Empty cart","role":"side","from":"/cart"}
    ],"links":[
      {"from":"/","to":"/products/[id]","label":"View product"},
      {"from":"/products/[id]","to":"/cart","label":"Add to cart"},
      {"from":"/products/[id]","to":"/cart","label":"Duplicate keeps the first"}
    ]},{"name":"Account","pages":[
      {"route":"/login","samplePath":"/login","name":"Log in","role":"main","from":null}
    ],"links":[]}]}
    """#

    @Test func parsesAGoodReply() throws {
        let plan = try #require(SiteFlowPlan.parse(reply: good))
        #expect(plan.flows.map(\.name) == ["Shopping", "Account"])
        let shopping = try #require(plan.flows.first)
        #expect(shopping.pages.map(\.route) == ["/", "/products/[id]", "/cart", "/cart/empty"])
        #expect(shopping.pages[2].samplePath == "/cart") // a route with no parameters is its own sample path
        #expect(shopping.pages[3].role == .side)
        #expect(shopping.pages[3].from == "/cart")
        #expect(shopping.links.count == 2)
        #expect(shopping.links[1].label == "Add to cart")
        #expect(plan.pageCount == 5)
    }

    @Test func findsTheJSONInsideProseAndFences() throws {
        let reply = "I'll read the router first.\n\nHere is the map {not json}:\n```json\n\(good)\n```\nDone."
        let plan = try #require(SiteFlowPlan.parse(reply: reply))
        #expect(plan.flows.count == 2)
    }

    @Test func ignoresBracesInsideStrings() throws {
        let reply = #"{"flows":[{"name":"Odd } name {","pages":[{"route":"/","samplePath":"/","name":"Home","role":"main","from":null}],"links":[]}]}"#
        #expect(try #require(SiteFlowPlan.parse(reply: reply)).flows.first?.name == "Odd } name {")
    }

    @Test func rejectsBadReferences() {
        func reply(_ pages: String, _ links: String = "[]") -> String {
            #"{"flows":[{"name":"F","pages":\#(pages),"links":\#(links)}]}"#
        }
        let home = #"{"route":"/","samplePath":"/","name":"Home","role":"main","from":null}"#
        // A side page hanging under a page that doesn't exist.
        #expect(SiteFlowPlan.parse(reply: reply("[\(home),{\"route\":\"/x\",\"samplePath\":\"/x\",\"name\":\"X\",\"role\":\"side\",\"from\":\"/nope\"}]")) == nil)
        // A link to a page that doesn't exist.
        #expect(SiteFlowPlan.parse(reply: reply("[\(home)]", #"[{"from":"/","to":"/nope","label":"Go"}]"#)) == nil)
        // Only side pages.
        #expect(SiteFlowPlan.parse(reply: reply(#"[{"route":"/a","samplePath":"/a","name":"A","role":"side","from":"/a"}]"#)) == nil)
        // A main page with a from.
        #expect(SiteFlowPlan.parse(reply: reply(#"[{"route":"/","samplePath":"/","name":"Home","role":"main","from":"/"}]"#)) == nil)
        // Duplicate routes.
        #expect(SiteFlowPlan.parse(reply: reply("[\(home),\(home)]")) == nil)
        // A parameter route with no real sample path.
        #expect(SiteFlowPlan.parse(reply: reply(#"[{"route":"/p/[id]","name":"P","role":"main","from":null}]"#)) == nil)
        // A sample path that still has a parameter in it.
        #expect(SiteFlowPlan.parse(reply: reply(#"[{"route":"/p/[id]","samplePath":"/p/[id]","name":"P","role":"main","from":null}]"#)) == nil)
        // Side pages that only point at each other never reach the main path.
        let loop = #"[{"route":"/","samplePath":"/","name":"H","role":"main","from":null},{"route":"/a","samplePath":"/a","name":"A","role":"side","from":"/b"},{"route":"/b","samplePath":"/b","name":"B","role":"side","from":"/a"}]"#
        #expect(SiteFlowPlan.parse(reply: reply(loop)) == nil)
        // An absolute URL is not a route.
        #expect(SiteFlowPlan.parse(reply: reply(#"[{"route":"https://x.com/","samplePath":"/","name":"H","role":"main","from":null}]"#)) == nil)
    }

    @Test func enforcesLimits() {
        let page = { (i: Int) in #"{"route":"/p\#(i)","samplePath":"/p\#(i)","name":"P\#(i)","role":"main","from":null}"# }
        let thirteen = (0..<13).map(page).joined(separator: ",")
        #expect(SiteFlowPlan.parse(reply: #"{"flows":[{"name":"F","pages":[\#(thirteen)],"links":[]}]}"#) == nil)
        let flow = { (i: Int) in #"{"name":"F\#(i)","pages":[\#(page(i))],"links":[]}"# }
        let five = (0..<5).map(flow).joined(separator: ",")
        #expect(SiteFlowPlan.parse(reply: #"{"flows":[\#(five)]}"#) == nil)
        let longLabel = String(repeating: "a", count: 81)
        #expect(SiteFlowPlan.parse(reply: #"{"flows":[{"name":"F","pages":[\#(page(0)),\#(page(1))],"links":[{"from":"/p0","to":"/p1","label":"\#(longLabel)"}]}]}"#) == nil)
        #expect(SiteFlowPlan.parse(reply: #"{"flows":[]}"#) == nil)
        #expect(SiteFlowPlan.parse(reply: "no json here") == nil)
        #expect(SiteFlowPlan.parse(reply: nil) == nil)
        // Two flows with the same name.
        #expect(SiteFlowPlan.parse(reply: #"{"flows":[\#(flow(0)),\#(flow(0))]}"#) == nil)
        // More links than save_site_flows accepts (40), even when they repeat one pair.
        let link = #"{"from":"/p0","to":"/p1","label":"Go"}"#
        let tooMany = Array(repeating: link, count: 41).joined(separator: ",")
        #expect(SiteFlowPlan.parse(reply: #"{"flows":[{"name":"F","pages":[\#(page(0)),\#(page(1))],"links":[\#(tooMany)]}]}"#) == nil)
    }

    @Test func encodesTheSavePayload() throws {
        let plan = try #require(SiteFlowPlan.parse(reply: good))
        let json = try #require(plan.wireJSON())
        #expect(json.contains(#""key":"/products/[id]""#))
        #expect(json.contains(#""samplePath":"/products/gooseneck-kettle""#))
        #expect(json.contains(#""purpose":null"#))
        let decoded = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
        #expect(decoded.count == 2)
        let first = try #require(decoded.first?["plan"] as? [String: Any])
        let screens = try #require(first["screens"] as? [[String: Any]])
        #expect(screens.count == 4)
        #expect(screens[0]["from"] is NSNull)
        #expect(screens[3]["from"] as? String == "/cart")
        #expect((first["links"] as? [[String: Any]])?.count == 2)
    }
}
