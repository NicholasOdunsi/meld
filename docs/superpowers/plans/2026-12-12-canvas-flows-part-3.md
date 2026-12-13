# Canvas prototype flows, Part 3 (GitHub flows) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The first time a linked GitHub site opens on the Mac Canvas, Orion reads the repo's code in the background, splits its pages into up to 4 flows, saves them, and replaces the Star area with one flow card per flow. The card you last played runs the live site with an address bar. The other cards show cached pictures.

**Architecture:** Pure parsing and route matching live in `OrionAppCore` (`SiteFlowPlan`, `SiteRouteMatcher`, `SiteFlowPlacement`). A background `SiteFlowMapper` on `FrameModel` runs a read-only Build Star with the map prompt, auto-approves read-only steps the way the explain path does, parses the reply and saves it through a new `window.__orionStream.saveSiteFlows` bridge call. That call runs a web server action that calls Part 2's `save_site_flows` RPC. The stored flows come back in the stream (`StreamSnapshot.flows`, Part 1 and Part 2). `NativeCanvasHost` then swaps the Star area for flow cards, and Part 1's `FlowCardLayer` draws them. For `.site` cards, Part 1's layer delegates the folded content to `FlowCardSiteContent`, which this plan fills in: a live `CanvasLivePreview` for one card, offscreen snapshots for the others.

**Tech Stack:** Swift 6.2, SwiftUI, WebKit (`WKWebView`), Swift Testing; Next.js server actions, zod, Supabase RPC, vitest.

## Assumptions about Part 1/2

The orchestrator must reconcile these with the Part 1 and Part 2 plans before Tasks 5–7 run. Tasks 1–4 depend on none of them.

1. **`StreamSnapshot.flows: [StreamFlow]`** exists (contract), and `StreamSnapshot.decode` reads the wire rows `{id, name, kind, status, starId, plan}` exactly as the contract says. `StreamFlow.id` is lowercased. `StreamFlow.starID` holds the Star's task id as sent (any case). The tests in Task 5 build streams with a `flows` field in that wire shape.
2. **`FlowCardSiteContent`** (Part 1 placeholder) has this init. Part 1's `FlowCardLayer` calls it for folded `.site` cards:
   ```swift
   FlowCardSiteContent(flow: PrototypeFlow, starID: String, shownKey: String?, isPlaying: Bool,
                       viewSize: CGSize, zoom: Double, frame: FrameModel)
   ```
   - `shownKey` is the card's `orionFlowShown` (nil = first main node).
   - `isPlaying` is the card's ▶ state.
   - `viewSize` is the folded content box below the card header, in view points.
   - `zoom` is `store.camera.zoom`.
   - `starID` comes from the card's `StreamFlow.starID`. `PrototypeFlow` doesn't carry it, so `FlowCardLayer` must look it up.
   - For `.site` cards, Part 1 opens no `LiveScreenSession` on ▶. It only flips `isPlaying`.
   - When a node is clicked in the expanded map, Part 1 sets `orionFlowShown` and folds. Part 3 sees `shownKey` change and moves the live page.
   - The placeholder is assumed to live at `apps/mac/Sources/Orion/Canvas/Flows/FlowCardSiteContent.swift`. Task 6 tells the executor to find it with `grep` either way.
3. **`BoardFactory.flowCard(flowID:rect:ids:)`** returns a non-deleted `.embeddable` element with `link == "orion-flow://" + flowID` and box == `rect`, and sets `orionFlowFoldedWidth` / `orionFlowFoldedHeight` from `rect`. **`BoardFactory.flowID(fromLink:)`** returns the lowercased uuid or nil.
4. **Part 1's placement (1g) adds cards only for `.design` flows.** Part 3 (Task 7) places `.site` cards, because they replace the Star area in place instead of going "right of everything".
5. **Part 1's expanded map outlines the current page for `.site` cards.** It does that by calling `SiteFlowSession.shared.currentRoute(starID:routes:)` (Task 6) with the flow's node keys and outlining the node whose `key` equals the result.
6. **Part 2's RPC** has the signature `save_site_flows(target_room_id uuid, target_star_id uuid, target_flows jsonb)`. `target_flows` is `[{name, plan}]`, with `plan` in the contract's `FlowPlan` jsonb shape. It is callable by room editors, and the generated Supabase types include it. On error it returns a PostgREST error, never a row with a status.
7. **Part 2's web poller refresh** re-reads `flows` whenever the stream bridge's task poller ticks (in `onStatuses`, beside `refreshScreens`). Task 3 calls `pollerRef.current?.notifyQueued()` after a save so the new flows arrive quickly.

## Global Constraints

- Mac app only. The web Canvas stays as it is. The only web change is the `saveSiteFlows` bridge handler and its server action.
- Map reply shape (spec 3a): `{ flows:[{ name, pages:[{ route, samplePath, name, role:"main"|"side", from:route|null }], links:[{ from, to, label ≤80 }] }] }`. At most 4 flows and 12 pages each.
- Validation follows spec 2b: 1–12 pages, at least one main page, main pages have `from: null` and are listed in path order (the first is the start), every side page's `from` exists, keys (routes) are unique within a flow, and every link endpoint exists.
- Snapshots: an offscreen `WKWebView` loads `previewURL + samplePath` at **1280×800**, waits for load + **800 ms**, then takes the picture. They are cached per Star + path.
- Only the card you last pressed ▶ on runs the live site. The others show a picture.
- Copy, verbatim: "Reading your code…", "I couldn't map this site's pages", "Refresh map", "on <page>".
- On an invalid map reply, Waly's bubble says "I couldn't map this site's pages" and the Star area stays as it is.
- Swift: no force unwraps, `try!`, `fatalError`, `print` or `AnyView`. Use OrionDesignSystem tokens (`OrionColorRole`, `OrionSpacing`, `OrionFont`, `OrionRadius`, `OrionSize`).
- Mac tests: `cd apps/mac && swift test --no-parallel --filter <Suite>`. Web: `pnpm --filter @meld/web exec vitest run <file>`.
- Commit messages end with `Co-Authored-By: <your model name> <noreply@anthropic.com>` (the contract's rule).

## File Structure

| File | Task | Responsibility |
|---|---|---|
| `apps/mac/Sources/OrionAppCore/Canvas/SiteFlowPlan.swift` (new) | 1 | Pull the first `{flows:…}` JSON object out of a Build reply, validate it, and encode the `saveSiteFlows` payload |
| `apps/mac/Tests/OrionAppCoreTests/Canvas/SiteFlowPlanTests.swift` (new) | 1 | Tests |
| `apps/mac/Sources/OrionAppCore/Canvas/SiteRouteMatcher.swift` (new) | 2 | Live URL path → best code route (`[param]`, `[...rest]`, `[[...rest]]`, `:param`, `*`, `(group)`) |
| `apps/mac/Tests/OrionAppCoreTests/Canvas/SiteRouteMatcherTests.swift` (new) | 2 | Tests |
| `apps/web/src/features/design/site-flows.ts` (new) | 3 | `saveSiteFlows` server action → `save_site_flows` RPC |
| `apps/web/src/features/design/site-flows.test.ts` (new) | 3 | Tests |
| `apps/web/src/features/native/bridge.ts` (modify) | 3 | `StreamHandlers.saveSiteFlows` type |
| `apps/web/src/features/native/native-stream-bridge.tsx` (+ `.test.tsx`) (modify) | 3 | Register the handler |
| `apps/mac/Sources/Orion/Canvas/SiteFlows/SiteSnapshots.swift` (new) | 4 | Per-Star+path picture cache, one render at a time |
| `apps/mac/Sources/Orion/Project/ScreenSnapshotter.swift` (modify) | 4 | `renderSite(url:size:settle:)` |
| `apps/mac/Tests/OrionTests/SiteSnapshotsTests.swift` (new) | 4 | Tests |
| `apps/mac/Sources/Orion/Canvas/SiteFlows/SiteFlowMapper.swift` (new) | 5 | Background map Build: send, auto-approve read-only steps, parse, save |
| `apps/mac/Sources/Orion/Workspace/Waly/WalyDevelopment.swift` (modify) | 5 | `.mapFlows` purpose + `mapFlowsPrompt` |
| `apps/mac/Sources/Orion/Workspace/Waly/WalyController.swift` (modify) | 5 | Exhaustive switch for `.mapFlows` |
| `apps/mac/Sources/Orion/Frame/FrameModel.swift` (modify) | 5 | `siteFlowMapper` property, `saveSiteFlows(roomID:starID:flowsJSON:)` |
| `apps/mac/Sources/Orion/Workspace/WorkspaceScreen.swift` (modify) | 5 | Waly bubble on map failure |
| `apps/mac/Tests/OrionTests/SiteFlowMapperTests.swift` (new) | 5 | Tests |
| `apps/mac/Sources/Orion/Project/CanvasLivePreview.swift` (modify) | 6 | Optional start path, path requests, current-path reports |
| `apps/mac/Sources/Orion/Canvas/SiteFlows/SiteFlowSession.swift` (new) | 6 | Last-played card per Star, live path per Star, current route |
| `FlowCardSiteContent.swift` (Part 1's file, replaced) | 6 | Live page or snapshot, address bar, Refresh map |
| `apps/mac/Tests/OrionTests/SiteFlowSessionTests.swift` (new) | 6 | Tests |
| `apps/mac/Sources/OrionAppCore/Canvas/SiteFlowPlacement.swift` (new) | 7 | Pure: replace a Star area with site flow cards, shift neighbours |
| `apps/mac/Tests/OrionAppCoreTests/Canvas/SiteFlowPlacementTests.swift` (new) | 7 | Tests |
| `apps/mac/Sources/Orion/Canvas/NativeCanvas.swift` (modify) | 7 | Auto-start mapping, place site cards, `focusStar` fits the cards |
| `apps/mac/Sources/Orion/Canvas/Live/StarPreviewLayer.swift` (modify) | 7 | "Reading your code…" in the Star area header |

## Task order

- **Tasks 1, 2, 3 and 4** have no dependencies and can run in parallel.
- **Task 5** needs Task 1 and Part 1's `StreamSnapshot.flows`.
- **Tasks 6 and 7** both need Task 5 and Part 1's 1f/1g, and they can run in parallel with each other. Task 6 also needs Tasks 2 and 4.

---

### Task 1: `SiteFlowPlan.parse` (pure) — parallel

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/SiteFlowPlan.swift`
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/SiteFlowPlanTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces (used by Task 5):
  - `public struct SiteFlowPlan: Equatable, Sendable` with nested `Role` (`main`, `side`), `Page { route, samplePath, name, role, from }`, `Link { from, to, label }` and `Flow { name, pages, links }`, plus `public let flows: [Flow]`.
  - `public var pageCount: Int`: distinct routes across all flows.
  - `public static func parse(reply: String?) -> SiteFlowPlan?`
  - `public func wireJSON() -> String?`: the JSON array `[{name, plan:{screens:[{key,name,role,from,purpose,samplePath}], links:[{from,to,label}]}}]`, with `key` = route and `purpose` = null. Slashes are not escaped and keys are sorted.

- [ ] **Step 1: Write the failing test**

```swift
// apps/mac/Tests/OrionAppCoreTests/Canvas/SiteFlowPlanTests.swift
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
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd apps/mac && swift test --no-parallel --filter SiteFlowPlanTests`
Expected: FAIL to compile with "cannot find 'SiteFlowPlan' in scope".

- [ ] **Step 3: Write the implementation**

```swift
// apps/mac/Sources/OrionAppCore/Canvas/SiteFlowPlan.swift
import Foundation

/// The site map a Build read from a linked repo: up to 4 flows of up to 12 pages each.
/// `parse` takes the first `{"flows": …}` object in the Build's reply and checks it the way
/// a design flow plan is checked (spec 2b). Any broken rule rejects the whole reply.
public struct SiteFlowPlan: Equatable, Sendable {
    public enum Role: String, Sendable { case main, side }

    public struct Page: Equatable, Sendable {
        public let route: String       // as written in code: "/products/[id]"
        public let samplePath: String  // a real path to open: "/products/gooseneck-kettle"
        public let name: String
        public let role: Role
        public let from: String?       // side pages only: the route it hangs under
    }

    public struct Link: Equatable, Sendable {
        public let from: String
        public let to: String
        public let label: String
    }

    public struct Flow: Equatable, Sendable {
        public let name: String
        public let pages: [Page]
        public let links: [Link]
    }

    public static let maxFlows = 4
    public static let maxPages = 12
    public static let maxLabel = 80
    public static let maxName = 120
    static let maxPathLength = 200
    static let maxReply = 100_000

    public let flows: [Flow]

    /// Distinct pages across every flow (a home page shared by two flows counts once).
    public var pageCount: Int { Set(flows.flatMap { $0.pages.map(\.route) }).count }

    public static func parse(reply: String?) -> SiteFlowPlan? {
        guard let reply, reply.utf16.count <= maxReply, let object = firstFlowsObject(in: reply),
              let rawFlows = object["flows"] as? [[String: Any]],
              (1...maxFlows).contains(rawFlows.count) else { return nil }
        var flows: [Flow] = []
        for raw in rawFlows {
            guard let flow = flow(from: raw) else { return nil }
            flows.append(flow)
        }
        let names = flows.map { $0.name.lowercased() }
        guard Set(names).count == names.count else { return nil }
        return SiteFlowPlan(flows: flows)
    }

    /// The `flows` argument of `window.__orionStream.saveSiteFlows`, as JSON text.
    public func wireJSON() -> String? {
        func nullable(_ value: String?) -> Any {
            if let value { return value }
            return NSNull()
        }
        let payload: [[String: Any]] = flows.map { flow in
            let screens: [[String: Any]] = flow.pages.map { page in
                ["key": page.route, "name": page.name, "role": page.role.rawValue,
                 "from": nullable(page.from), "purpose": NSNull(), "samplePath": page.samplePath]
            }
            let links: [[String: Any]] = flow.links.map { ["from": $0.from, "to": $0.to, "label": $0.label] }
            return ["name": flow.name, "plan": ["screens": screens, "links": links]]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: Validation

    private static func flow(from raw: [String: Any]) -> Flow? {
        guard let name = trimmed(raw["name"], max: maxName),
              let rawPages = raw["pages"] as? [[String: Any]],
              (1...maxPages).contains(rawPages.count) else { return nil }
        var pages: [Page] = []
        for rawPage in rawPages {
            guard let page = page(from: rawPage) else { return nil }
            pages.append(page)
        }
        let routes = pages.map(\.route)
        let known = Set(routes)
        guard known.count == routes.count, pages.contains(where: { $0.role == .main }) else { return nil }
        let parents = Dictionary(uniqueKeysWithValues: pages.compactMap { page in page.from.map { (page.route, $0) } })
        for page in pages where page.role == .side {
            guard let from = page.from, from != page.route, known.contains(from),
                  reachesMain(page.route, parents: parents, pages: pages) else { return nil }
        }
        let rawLinks = raw["links"] as? [[String: Any]] ?? []
        var links: [Link] = []
        var seen: Set<String> = []
        for rawLink in rawLinks {
            guard let from = rawLink["from"] as? String, let to = rawLink["to"] as? String,
                  known.contains(from), known.contains(to), from != to,
                  let label = trimmed(rawLink["label"], max: maxLabel) else { return nil }
            // Duplicate (from, to) pairs keep the first label.
            guard seen.insert(from + "\u{1f}" + to).inserted else { continue }
            links.append(Link(from: from, to: to, label: label))
        }
        return Flow(name: name, pages: pages, links: links)
    }

    private static func page(from raw: [String: Any]) -> Page? {
        guard let route = trimmed(raw["route"], max: maxPathLength), isRoute(route),
              let name = trimmed(raw["name"], max: maxName),
              let roleText = raw["role"] as? String, let role = Role(rawValue: roleText) else { return nil }
        let from: String?
        switch raw["from"] {
        case nil, is NSNull: from = nil
        case let text as String: from = text.trimmingCharacters(in: .whitespacesAndNewlines)
        default: return nil
        }
        guard (role == .main) == (from == nil) else { return nil }
        let given = trimmed(raw["samplePath"], max: maxPathLength)
        let samplePath: String
        if let given {
            samplePath = given
        } else if !isDynamic(route) {
            samplePath = route
        } else {
            return nil
        }
        guard isSamplePath(samplePath) else { return nil }
        return Page(route: route, samplePath: samplePath, name: name, role: role, from: from)
    }

    /// A side page must hang, through other side pages, under a main page.
    private static func reachesMain(_ route: String, parents: [String: String], pages: [Page]) -> Bool {
        let roles = Dictionary(uniqueKeysWithValues: pages.map { ($0.route, $0.role) })
        var current = route
        for _ in 0..<pages.count {
            guard let parent = parents[current] else { return false }
            if roles[parent] == .main { return true }
            current = parent
        }
        return false
    }

    private static func trimmed(_ value: Any?, max: Int) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, text.count <= max else { return nil }
        return text
    }

    static func isRoute(_ text: String) -> Bool {
        text.hasPrefix("/") && !text.hasPrefix("//") && !text.contains("://")
            && !text.contains(where: { $0.isWhitespace || $0 == "?" || $0 == "#" })
    }

    static func isDynamic(_ route: String) -> Bool {
        route.contains("[") || route.split(separator: "/").contains { $0.hasPrefix(":") || $0 == "*" }
    }

    static func isSamplePath(_ text: String) -> Bool {
        isRoute(text) && !isDynamic(text) && !text.contains("]")
    }

    // MARK: Finding the JSON

    private static let openBrace = UInt8(ascii: "{")
    private static let closeBrace = UInt8(ascii: "}")
    private static let quote = UInt8(ascii: "\"")
    private static let backslash = UInt8(ascii: "\\")

    /// The first balanced `{…}` in `text` that is a JSON object with a `flows` key.
    static func firstFlowsObject(in text: String) -> [String: Any]? {
        let bytes = Array(text.utf8)
        var start = 0
        while start < bytes.count, let open = bytes[start...].firstIndex(of: openBrace) {
            if let close = matchingClose(bytes, from: open),
               let object = try? JSONSerialization.jsonObject(with: Data(bytes[open...close])) as? [String: Any],
               object["flows"] != nil {
                return object
            }
            start = open + 1
        }
        return nil
    }

    private static func matchingClose(_ bytes: [UInt8], from open: Int) -> Int? {
        var depth = 0
        var inString = false
        var escaped = false
        for index in open..<bytes.count {
            let byte = bytes[index]
            if inString {
                if escaped {
                    escaped = false
                } else if byte == backslash {
                    escaped = true
                } else if byte == quote {
                    inString = false
                }
                continue
            }
            if byte == quote {
                inString = true
            } else if byte == openBrace {
                depth += 1
            } else if byte == closeBrace {
                depth -= 1
                if depth == 0 { return index }
            }
        }
        return nil
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `cd apps/mac && swift test --no-parallel --filter SiteFlowPlanTests`
Expected: PASS (6 tests).

- [ ] **Step 5: Commit**

```bash
git add apps/mac/Sources/OrionAppCore/Canvas/SiteFlowPlan.swift apps/mac/Tests/OrionAppCoreTests/Canvas/SiteFlowPlanTests.swift
git commit -m "Mac: parse and validate a Build's site map reply

Co-Authored-By: <your model name> <noreply@anthropic.com>"
```

---

### Task 2: `SiteRouteMatcher` (pure) — parallel

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/SiteRouteMatcher.swift`
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/SiteRouteMatcherTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces (used by Task 6): `public enum SiteRouteMatcher { public static func match(path: String, routes: [String]) -> String? }`. It returns the most specific route (an element of `routes`, unchanged) that matches the live URL path, or nil. Static segments beat `[param]`/`:param`, which beat `[...rest]`, which beats `[[...rest]]`/`*`. Earlier segments matter more. On a tie the first route wins.

- [ ] **Step 1: Write the failing test**

```swift
// apps/mac/Tests/OrionAppCoreTests/Canvas/SiteRouteMatcherTests.swift
import Testing
@testable import OrionAppCore

struct SiteRouteMatcherTests {
    private let routes = ["/", "/products", "/products/[id]", "/products/new", "/blog/[...slug]",
                          "/docs/[[...page]]", "/(shop)/cart", "/users/:id/posts", "/files/*"]

    @Test func matchesStaticAndRoot() {
        #expect(SiteRouteMatcher.match(path: "/", routes: routes) == "/")
        #expect(SiteRouteMatcher.match(path: "/products", routes: routes) == "/products")
        #expect(SiteRouteMatcher.match(path: "/products/", routes: routes) == "/products")
    }

    @Test func staticBeatsParameter() {
        #expect(SiteRouteMatcher.match(path: "/products/new", routes: routes) == "/products/new")
        #expect(SiteRouteMatcher.match(path: "/products/gooseneck-kettle", routes: routes) == "/products/[id]")
    }

    @Test func catchAllsNeedTheRightNumberOfSegments() {
        #expect(SiteRouteMatcher.match(path: "/blog/2026/hello", routes: routes) == "/blog/[...slug]")
        #expect(SiteRouteMatcher.match(path: "/blog", routes: routes) == nil)
        #expect(SiteRouteMatcher.match(path: "/docs", routes: routes) == "/docs/[[...page]]")
        #expect(SiteRouteMatcher.match(path: "/docs/a/b", routes: routes) == "/docs/[[...page]]")
    }

    @Test func ignoresGroupsQueriesAndEncoding() {
        #expect(SiteRouteMatcher.match(path: "/cart?step=2#top", routes: routes) == "/(shop)/cart")
        #expect(SiteRouteMatcher.match(path: "/products/caf%C3%A9", routes: routes) == "/products/[id]")
    }

    @Test func supportsColonAndStarRoutes() {
        #expect(SiteRouteMatcher.match(path: "/users/42/posts", routes: routes) == "/users/:id/posts")
        #expect(SiteRouteMatcher.match(path: "/files/a/b.png", routes: routes) == "/files/*")
    }

    @Test func noMatchIsNil() {
        #expect(SiteRouteMatcher.match(path: "/nowhere/at/all", routes: routes) == nil)
        #expect(SiteRouteMatcher.match(path: "/products/1/extra", routes: routes) == nil)
        #expect(SiteRouteMatcher.match(path: "/x", routes: []) == nil)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd apps/mac && swift test --no-parallel --filter SiteRouteMatcherTests`
Expected: FAIL to compile with "cannot find 'SiteRouteMatcher' in scope".

- [ ] **Step 3: Write the implementation**

```swift
// apps/mac/Sources/OrionAppCore/Canvas/SiteRouteMatcher.swift
import Foundation

/// Which code route a live page is on. Understands Next.js (`[id]`, `[...rest]`, `[[...rest]]`,
/// `(group)`) and React Router (`:id`, `*`) routes.
public enum SiteRouteMatcher {
    private enum Segment {
        case literal(String), parameter, catchAll, optionalCatchAll

        /// Higher is more specific.
        var rank: Int {
            switch self {
            case .literal: 3
            case .parameter: 2
            case .catchAll: 1
            case .optionalCatchAll: 0
            }
        }
    }

    public static func match(path: String, routes: [String]) -> String? {
        let parts = pathSegments(path)
        var best: (route: String, ranks: [Int])?
        for route in routes {
            guard let ranks = ranks(of: route, for: parts) else { continue }
            if let current = best, !current.ranks.lexicographicallyPrecedes(ranks) { continue }
            best = (route, ranks)
        }
        return best?.route
    }

    private static func ranks(of route: String, for path: [String]) -> [Int]? {
        let segments = routeSegments(route)
        var ranks: [Int] = []
        var index = 0
        for (position, segment) in segments.enumerated() {
            switch segment {
            case .catchAll, .optionalCatchAll:
                guard position == segments.count - 1 else { return nil }
                if case .catchAll = segment, index >= path.count { return nil }
                ranks.append(segment.rank)
                return ranks
            case .parameter:
                guard index < path.count else { return nil }
                ranks.append(segment.rank)
                index += 1
            case .literal(let text):
                guard index < path.count, path[index] == text else { return nil }
                ranks.append(segment.rank)
                index += 1
            }
        }
        return index == path.count ? ranks : nil
    }

    private static func pathSegments(_ path: String) -> [String] {
        let bare = path.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? ""
        return bare.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
    }

    private static func routeSegments(_ route: String) -> [Segment] {
        route.split(separator: "/").compactMap { raw -> Segment? in
            let part = String(raw)
            if part.hasPrefix("(") && part.hasSuffix(")") { return nil } // route groups aren't in the URL
            if part.hasPrefix("[[...") && part.hasSuffix("]]") { return .optionalCatchAll }
            if part.hasPrefix("[...") && part.hasSuffix("]") { return .catchAll }
            if part.hasPrefix("[") && part.hasSuffix("]") { return .parameter }
            if part == "*" { return .optionalCatchAll }
            if part.hasPrefix(":") && part.count > 1 { return .parameter }
            return .literal(part)
        }
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `cd apps/mac && swift test --no-parallel --filter SiteRouteMatcherTests`
Expected: PASS (6 tests).

- [ ] **Step 5: Commit**

```bash
git add apps/mac/Sources/OrionAppCore/Canvas/SiteRouteMatcher.swift apps/mac/Tests/OrionAppCoreTests/Canvas/SiteRouteMatcherTests.swift
git commit -m "Mac: match a live page path to its code route

Co-Authored-By: <your model name> <noreply@anthropic.com>"
```

---

### Task 3: Web `saveSiteFlows` bridge handler — parallel

**Files:**
- Create: `apps/web/src/features/design/site-flows.ts`
- Create: `apps/web/src/features/design/site-flows.test.ts`
- Modify: `apps/web/src/features/native/bridge.ts` (the `StreamHandlers` type)
- Modify: `apps/web/src/features/native/native-stream-bridge.tsx` (imports + `registerStreamHandler` object)
- Modify: `apps/web/src/features/native/native-stream-bridge.test.tsx`

**Interfaces:**
- Consumes: Part 2's RPC `save_site_flows(target_room_id, target_star_id, target_flows)` (Assumption 6).
- Produces (used by Task 5's Mac call): `window.__orionStream.saveSiteFlows({ roomId, starId, flows: Array<{ name, plan }> }) -> { status: "saved" } | { status: "error" }`, exactly as the contract says.

- [ ] **Step 1: Write the failing server-action test**

```ts
// apps/web/src/features/design/site-flows.test.ts
import { beforeEach, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({ createClient: vi.fn() }));
vi.mock("@/lib/supabase/server", () => ({ createClient: mocks.createClient }));

import { saveSiteFlows } from "./site-flows";

const roomId = "40000000-0000-4000-8000-000000000001";
const starId = "50000000-0000-4000-8000-000000000001";
const rpc = vi.fn();

const flow = {
  name: "Shopping",
  plan: {
    screens: [
      { key: "/", name: "Home", role: "main", from: null, purpose: null, samplePath: "/" },
      { key: "/products/[id]", name: "Product", role: "main", from: null, purpose: null, samplePath: "/products/kettle" },
      { key: "/cart/empty", name: "Empty cart", role: "side", from: "/", purpose: null, samplePath: "/cart/empty" },
    ],
    links: [{ from: "/", to: "/products/[id]", label: "View product" }],
  },
};

beforeEach(() => {
  rpc.mockReset();
  mocks.createClient.mockResolvedValue({ rpc });
});

it("saves a Star's site flows through the RPC", async () => {
  rpc.mockResolvedValueOnce({ data: null, error: null });
  expect(await saveSiteFlows({ roomId, starId, flows: [flow] })).toEqual({ status: "saved" });
  expect(rpc).toHaveBeenCalledExactlyOnceWith("save_site_flows", {
    target_room_id: roomId, target_star_id: starId, target_flows: [flow],
  });
});

it("reports an error when the RPC refuses", async () => {
  rpc.mockResolvedValueOnce({ data: null, error: { message: "forbidden" } });
  expect(await saveSiteFlows({ roomId, starId, flows: [flow] })).toEqual({ status: "error" });
});

it("reports an error when the client throws", async () => {
  mocks.createClient.mockRejectedValueOnce(new Error("offline"));
  expect(await saveSiteFlows({ roomId, starId, flows: [flow] })).toEqual({ status: "error" });
});

it("rejects malformed maps without calling the RPC", async () => {
  const tooMany = Array.from({ length: 5 }, (_, i) => ({ ...flow, name: `F${i}` }));
  const badLink = { ...flow, plan: { ...flow.plan, links: [{ from: "/", to: "/nope", label: "Go" }] } };
  const badSide = { ...flow, plan: { ...flow.plan, screens: [flow.plan.screens[0], { ...flow.plan.screens[2], from: "/nope" }] } };
  const noMain = { ...flow, plan: { screens: [flow.plan.screens[2]], links: [] } };
  for (const flows of [[], tooMany, [badLink], [badSide], [noMain]]) {
    expect(await saveSiteFlows({ roomId, starId, flows })).toEqual({ status: "error" });
  }
  expect(await saveSiteFlows({ roomId: "not-a-uuid", starId, flows: [flow] })).toEqual({ status: "error" });
  expect(rpc).not.toHaveBeenCalled();
});
```

- [ ] **Step 2: Run it to verify it fails**

Run: `pnpm --filter @meld/web exec vitest run src/features/design/site-flows.test.ts`
Expected: FAIL with "Failed to resolve import "./site-flows"".

- [ ] **Step 3: Write the server action**

```ts
// apps/web/src/features/design/site-flows.ts
"use server";

import { z } from "zod";
import { createClient } from "@/lib/supabase/server";

const Key = z.string().trim().min(1).max(200);
const Screen = z.object({
  key: Key,
  name: z.string().trim().min(1).max(120),
  role: z.enum(["main", "side"]),
  from: Key.nullable(),
  purpose: z.null(),
  samplePath: Key,
});
const Link = z.object({ from: Key, to: Key, label: z.string().trim().min(1).max(80) });
const Flow = z.object({
  name: z.string().trim().min(1).max(120),
  plan: z.object({ screens: z.array(Screen).min(1).max(12), links: z.array(Link).max(144) }),
}).superRefine((flow, context) => {
  const keys = new Set(flow.plan.screens.map((screen) => screen.key));
  const valid = keys.size === flow.plan.screens.length
    && flow.plan.screens.some((screen) => screen.role === "main")
    && flow.plan.screens.every((screen) =>
      screen.role === "main" ? screen.from === null : screen.from !== null && keys.has(screen.from))
    && flow.plan.links.every((link) => keys.has(link.from) && keys.has(link.to));
  if (!valid) context.addIssue({ code: z.ZodIssueCode.custom, message: "Invalid site flow." });
});
const Input = z.object({
  roomId: z.string().uuid(),
  starId: z.string().uuid(),
  flows: z.array(Flow).min(1).max(4),
});

export type SaveSiteFlowsResult = { status: "saved" } | { status: "error" };

/** Replaces one Star's site flows with the map the Mac read from its code. */
export async function saveSiteFlows(input: unknown): Promise<SaveSiteFlowsResult> {
  const parsed = Input.safeParse(input);
  if (!parsed.success) return { status: "error" };
  try {
    const supabase = await createClient(new Headers());
    const { error } = await supabase.rpc("save_site_flows", {
      target_room_id: parsed.data.roomId,
      target_star_id: parsed.data.starId,
      target_flows: parsed.data.flows,
    });
    return error ? { status: "error" } : { status: "saved" };
  } catch {
    return { status: "error" };
  }
}
```

If `tsc` (Step 8) reports that `"save_site_flows"` is not a known RPC, Part 2's generated types aren't in yet. Stop and report it. Don't cast it away.

- [ ] **Step 4: Run it to verify it passes**

Run: `pnpm --filter @meld/web exec vitest run src/features/design/site-flows.test.ts`
Expected: PASS (4 tests).

- [ ] **Step 5: Add the bridge type**

In `apps/web/src/features/native/bridge.ts`, inside `export type StreamHandlers = {`, find the line:

```ts
  retryDesignProposal: (input: { roomId: string; messageId: string }) => Promise<FrameResult>;
```

and insert directly **above** it:

```ts
  saveSiteFlows?: (input: { roomId: string; starId: string; flows: unknown }) => Promise<{ status: "saved" } | { status: "error" }>;
```

- [ ] **Step 6: Write the failing bridge test**

In `apps/web/src/features/native/native-stream-bridge.test.tsx`:

(a) In the `vi.hoisted(() => ({` object, find `  loadRoomScreen: vi.fn(),` and insert directly below it:

```ts
  saveSiteFlows: vi.fn(),
```

(b) Find the line `vi.mock("@/features/canvas/screen-preview-doc", () => ({ buildFramePreviewDoc: () => "<html>doc</html>" }));` and insert directly below it:

```ts
vi.mock("@/features/design/site-flows", () => ({ saveSiteFlows: mocks.saveSiteFlows }));
```

(c) Find `  it("unsubscribes and unregisters on unmount", async () => {` and insert directly **above** it:

```tsx
  it("saves a site map for the current room only", async () => {
    mocks.saveSiteFlows.mockResolvedValue({ status: "saved" });
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    const bridge = (window as TestWindow).__orionStream!;
    const flows = [{ name: "Shopping", plan: { screens: [], links: [] } }];
    expect(await bridge.saveSiteFlows!({ roomId: "other", starId: "s1", flows })).toEqual({ status: "error" });
    expect(mocks.saveSiteFlows).not.toHaveBeenCalled();
    expect(await bridge.saveSiteFlows!({ roomId: "r1", starId: "s1", flows })).toEqual({ status: "saved" });
    expect(mocks.saveSiteFlows).toHaveBeenCalledExactlyOnceWith({ roomId: "r1", starId: "s1", flows });
  });

```

Run: `pnpm --filter @meld/web exec vitest run src/features/native/native-stream-bridge.test.tsx -t "saves a site map"`
Expected: FAIL with "bridge.saveSiteFlows is not a function".

- [ ] **Step 7: Register the handler**

In `apps/web/src/features/native/native-stream-bridge.tsx`:

(a) Find `import { nameCanvasScreen } from "@/features/design/canvas-screen-name";` and insert directly below it:

```ts
import { saveSiteFlows } from "@/features/design/site-flows";
```

(b) Inside the `registerStreamHandler({` object, find the line `      retryDesignProposal: async (input) => {` and insert directly **above** it:

```ts
      saveSiteFlows: async (input) => {
        if (input.roomId !== roomId) return { status: "error" };
        const result = await saveSiteFlows(input);
        // The poller re-reads the room's flows, so the new cards arrive without waiting for the next tick.
        if (result.status === "saved") pollerRef.current?.notifyQueued();
        return result;
      },
```

- [ ] **Step 8: Run the tests and the type check**

Run: `pnpm --filter @meld/web exec vitest run src/features/native/native-stream-bridge.test.tsx src/features/design/site-flows.test.ts`
Expected: PASS (all tests in both files).

Run: `pnpm --filter @meld/web exec tsc --noEmit -p .`
Expected: no errors in `site-flows.ts`, `bridge.ts` or `native-stream-bridge.tsx`.

- [ ] **Step 9: Commit**

```bash
git add apps/web/src/features/design/site-flows.ts apps/web/src/features/design/site-flows.test.ts apps/web/src/features/native/bridge.ts apps/web/src/features/native/native-stream-bridge.tsx apps/web/src/features/native/native-stream-bridge.test.tsx
git commit -m "Web: saveSiteFlows bridge call for the Mac's site map

Co-Authored-By: <your model name> <noreply@anthropic.com>"
```

---

### Task 4: Site snapshot cache — parallel

**Files:**
- Modify: `apps/mac/Sources/Orion/Project/ScreenSnapshotter.swift` (new extension, placed before `private final class LiveReadyHandler`)
- Create: `apps/mac/Sources/Orion/Canvas/SiteFlows/SiteSnapshots.swift`
- Test: `apps/mac/Tests/OrionTests/SiteSnapshotsTests.swift`

**Interfaces:**
- Consumes: `PageRoute.url(base:route:)` (exists, `apps/mac/Sources/Orion/Canvas/Edit/PagesTab.swift`) and the file-private `LoadWaiter` in `ScreenSnapshotter.swift`.
- Produces (used by Task 6):
  - `ScreenSnapshotter.renderSite(url: URL, size: CGSize, settle: Duration = .milliseconds(800)) async -> NSImage?`
  - `@MainActor @Observable final class SiteSnapshots` with:
    - `static let shared`
    - `static let pageSize = CGSize(width: 1280, height: 800)`
    - `init(render:)`
    - `func image(starID: String, path: String) -> NSImage?`
    - `func load(starID: String, base: URL, path: String) async -> NSImage?`
    - `func forget(starID: String)`

- [ ] **Step 1: Write the failing tests**

```swift
// apps/mac/Tests/OrionTests/SiteSnapshotsTests.swift
import AppKit
import Foundation
import Testing
@testable import Orion

@MainActor
struct SiteSnapshotsTests {
    private func base() throws -> URL { try #require(URL(string: "http://127.0.0.1:3000/")) }

    @Test func rendersOncePerStarAndPathAtTheFixedSize() async throws {
        var calls: [(URL, CGSize)] = []
        let snapshots = SiteSnapshots { url, size in
            calls.append((url, size))
            return NSImage(size: size)
        }
        let first = await snapshots.load(starID: "STAR", base: try base(), path: "/products/kettle")
        let again = await snapshots.load(starID: "star", base: try base(), path: "/products/kettle")
        #expect(first != nil)
        #expect(again === first)
        #expect(calls.count == 1)
        #expect(calls.first?.0.absoluteString == "http://127.0.0.1:3000/products/kettle")
        #expect(calls.first?.1 == CGSize(width: 1280, height: 800))
        #expect(snapshots.image(starID: "star", path: "/products/kettle") === first)
        #expect(snapshots.image(starID: "star", path: "/cart") == nil)
    }

    @Test func rendersOneAtATimeAndSharesAnInFlightRender() async throws {
        var active = 0
        var peak = 0
        var calls = 0
        let snapshots = SiteSnapshots { _, size in
            calls += 1
            active += 1
            peak = max(peak, active)
            try? await Task.sleep(for: .milliseconds(30))
            active -= 1
            return NSImage(size: size)
        }
        let url = try base()
        async let a = snapshots.load(starID: "s", base: url, path: "/a")
        async let b = snapshots.load(starID: "s", base: url, path: "/b")
        async let c = snapshots.load(starID: "s", base: url, path: "/a")
        let results = await [a, b, c]
        #expect(results.allSatisfy { $0 != nil })
        #expect(peak == 1)
        #expect(calls == 2)
    }

    @Test func aFailedPictureIsNotRetriedUntilForgotten() async throws {
        var calls = 0
        let snapshots = SiteSnapshots { _, _ in
            calls += 1
            return nil
        }
        #expect(await snapshots.load(starID: "s", base: try base(), path: "/") == nil)
        #expect(await snapshots.load(starID: "s", base: try base(), path: "/") == nil)
        #expect(calls == 1)
        snapshots.forget(starID: "S")
        _ = await snapshots.load(starID: "s", base: try base(), path: "/")
        #expect(calls == 2)
    }

    @Test func forgetDropsOnlyThatStar() async throws {
        let snapshots = SiteSnapshots { _, size in NSImage(size: size) }
        _ = await snapshots.load(starID: "one", base: try base(), path: "/")
        _ = await snapshots.load(starID: "two", base: try base(), path: "/")
        snapshots.forget(starID: "one")
        #expect(snapshots.image(starID: "one", path: "/") == nil)
        #expect(snapshots.image(starID: "two", path: "/") != nil)
    }

    @Test func renderSiteTakesAPictureOfARealPage() async throws {
        let html = #"<html><body style="margin:0;background:#f97316"></body></html>"#
        let url = try #require(URL(string: "data:text/html;base64," + Data(html.utf8).base64EncodedString()))
        let image = try #require(await ScreenSnapshotter.renderSite(url: url, size: CGSize(width: 320, height: 200),
                                                                    settle: .milliseconds(50)))
        #expect(image.size.width > 0)
        let tiff = try #require(image.tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))
        let colour = try #require(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        #expect(colour.redComponent > 0.8 && colour.blueComponent < 0.4) // orange, not blank
    }
}
```

- [ ] **Step 2: Run to verify they fail**

Run: `cd apps/mac && swift test --no-parallel --filter SiteSnapshotsTests`
Expected: FAIL to compile with "cannot find 'SiteSnapshots' in scope".

- [ ] **Step 3: Add `renderSite`**

In `apps/mac/Sources/Orion/Project/ScreenSnapshotter.swift`, find the line:

```swift
@MainActor
private final class LiveReadyHandler: NSObject, WKScriptMessageHandler {
```

and insert directly **above** it:

```swift
extension ScreenSnapshotter {
    /// A picture of a running site page (a GitHub flow card that isn't live). Loads `url` in an
    /// offscreen window at `size`, waits for the load plus `settle`, then takes the picture.
    static func renderSite(url: URL, size: CGSize, settle: Duration = .milliseconds(800)) async -> NSImage? {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: configuration)
        let window = NSWindow(contentRect: CGRect(x: -30_000, y: -30_000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }

        let waiter = LoadWaiter()
        view.navigationDelegate = waiter
        view.load(URLRequest(url: url))
        guard await waiter.finished(timeout: .seconds(15)) else { return nil }
        try? await Task.sleep(for: settle)
        let snapshot = WKSnapshotConfiguration()
        snapshot.rect = CGRect(origin: .zero, size: size)
        return try? await view.takeSnapshot(configuration: snapshot)
    }
}

```

- [ ] **Step 4: Write the cache**

```swift
// apps/mac/Sources/Orion/Canvas/SiteFlows/SiteSnapshots.swift
import AppKit
import Foundation
import Observation

/// Pictures of a running site's pages for flow cards that aren't live, cached per Star + path.
/// One page renders at a time so a map with many cards doesn't load many sites at once.
@MainActor
@Observable
final class SiteSnapshots {
    typealias Render = @MainActor (URL, CGSize) async -> NSImage?

    static let shared = SiteSnapshots()
    /// Every picture is taken at this size (spec 3b).
    static let pageSize = CGSize(width: 1280, height: 800)

    private(set) var images: [String: NSImage] = [:]
    @ObservationIgnored private var failed: Set<String> = []
    @ObservationIgnored private var inFlight: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored private let render: Render

    init(render: @escaping Render = { url, size in await ScreenSnapshotter.renderSite(url: url, size: size) }) {
        self.render = render
    }

    static func key(starID: String, path: String) -> String { starID.lowercased() + "\u{1f}" + path }

    func image(starID: String, path: String) -> NSImage? {
        images[Self.key(starID: starID, path: path)]
    }

    /// The cached picture, or a new one from `base + path`. A failure is remembered until `forget`.
    @discardableResult
    func load(starID: String, base: URL, path: String) async -> NSImage? {
        let key = Self.key(starID: starID, path: path)
        if let image = images[key] { return image }
        if failed.contains(key) { return nil }
        if let running = inFlight[key] {
            await running.value
            return images[key]
        }
        guard let url = PageRoute.url(base: base, route: path) else { return nil }
        let previous = last
        let render = render
        let task = Task { @MainActor [weak self] in
            await previous?.value
            let image = await render(url, Self.pageSize)
            guard let self else { return }
            if let image { self.images[key] = image } else { self.failed.insert(key) }
            self.inFlight[key] = nil
        }
        inFlight[key] = task
        last = task
        await task.value
        return images[key]
    }

    /// Drops a Star's pictures (after Refresh map, or when its code changed).
    func forget(starID: String) {
        let prefix = starID.lowercased() + "\u{1f}"
        images = images.filter { !$0.key.hasPrefix(prefix) }
        failed = failed.filter { !$0.hasPrefix(prefix) }
    }
}
```

- [ ] **Step 5: Run the tests**

Run: `cd apps/mac && swift test --no-parallel --filter SiteSnapshotsTests`
Expected: PASS (5 tests).

- [ ] **Step 6: Commit**

```bash
git add apps/mac/Sources/Orion/Project/ScreenSnapshotter.swift apps/mac/Sources/Orion/Canvas/SiteFlows/SiteSnapshots.swift apps/mac/Tests/OrionTests/SiteSnapshotsTests.swift
git commit -m "Mac: cached 1280x800 pictures of a running site's pages

Co-Authored-By: <your model name> <noreply@anthropic.com>"
```

---

### Task 5: Map Build (`.mapFlows`), save, and failure bubble — after Task 1 and Part 1's `StreamSnapshot.flows`

**Files:**
- Modify: `apps/mac/Sources/Orion/Workspace/Waly/WalyDevelopment.swift`
- Modify: `apps/mac/Sources/Orion/Workspace/Waly/WalyController.swift` (`resumeSetup`)
- Modify: `apps/mac/Sources/Orion/Frame/FrameModel.swift`
- Modify: `apps/mac/Sources/Orion/Workspace/WorkspaceScreen.swift` (`.onAppear`)
- Create: `apps/mac/Sources/Orion/Canvas/SiteFlows/SiteFlowMapper.swift`
- Test: `apps/mac/Tests/OrionTests/SiteFlowMapperTests.swift`

**Interfaces:**
- Consumes:
  - `SiteFlowPlan.parse(reply:)`, `.pageCount` and `.wireJSON()` (Task 1).
  - `StreamSnapshot.flows`, `StreamFlow.kind` and `StreamFlow.starID` (Part 1, contract).
  - Existing code: `WalyDevelopment.preparationStar(in:prompt:excluding:)`, `FrameModel.sendStream(_:provider:model:attachmentIDs:starTaskID:build:)`, `FrameModel.answerBuildApproval(starID:requestID:approve:)` and `WalyApproval.read(_:)`.
  - The `saveSiteFlows` bridge call (Task 3).
- Produces (used by Tasks 6 and 7):
  - `WalyDevelopment.Purpose.mapFlows` and `WalyDevelopment.mapFlowsPrompt`.
  - `FrameModel.siteFlowMapper: SiteFlowMapper`.
  - `FrameModel.saveSiteFlows(roomID: String, starID: String, flowsJSON: String) async -> Bool`.
  - `SiteFlowMapper`:
    - `enum Phase: Equatable { case reading, saving(pages: Int) }`
    - `func phase(for starID: String) -> Phase?`
    - `static func statusText(_ phase: Phase?) -> String?`
    - `static func hasSiteFlows(_ stream: StreamSnapshot, starID: String) -> Bool`
    - `func startIfNeeded(starID: String, frame: FrameModel)`
    - `func refresh(starID: String, frame: FrameModel)`
    - `func run(starID: String, frame: FrameModel, fresh: Bool) async`
    - `var onFailure: (@MainActor () -> Void)?`

- [ ] **Step 1: Write the failing tests**

```swift
// apps/mac/Tests/OrionTests/SiteFlowMapperTests.swift
import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct SiteFlowMapperTests {
    private let siteStar = "11111111-1111-4111-8111-111111111111"
    private let mapStar = "22222222-2222-4222-8222-222222222222"
    private let date = "2026-12-12T10:00:00.000Z"
    private let reply = #"""
    I'll read the routes first.

    {"flows":[{"name":"Shopping","pages":[
      {"route":"/","samplePath":"/","name":"Home","role":"main","from":null},
      {"route":"/products/[id]","samplePath":"/products/kettle","name":"Product","role":"main","from":null}
    ],"links":[{"from":"/","to":"/products/[id]","label":"View product"}]}]}
    """#

    private func makeFrame() -> (FrameModel, FakeFrameCommander) {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(FrameSnapshot(
            workspaceID: "ws", path: "/ws/rooms/main",
            projects: [FrameProject(id: "p1", name: "Orion", icon: "rocket", color: "teal")],
            tabs: [FrameTab(id: "main", projectID: "p1", name: "Main", createdAt: "1")],
            hasTasteUpdates: false))
        return (frame, commander)
    }

    private func stream(messages: [[String: Any]] = [], stars: [[String: Any]] = [],
                        flows: [[String: Any]] = []) throws -> StreamSnapshot {
        try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "buildCodeName": "acme/shop", "messages": messages, "stars": stars, "flows": flows,
        ]))
    }

    private var request: [String: Any] {
        ["id": "map-request", "authorKind": "human", "authorName": "Ada",
         "text": WalyDevelopment.mapFlowsPrompt, "createdAt": date]
    }

    private func fastMapper() -> SiteFlowMapper {
        let mapper = SiteFlowMapper()
        mapper.pollInterval = .milliseconds(5)
        mapper.starTimeout = .milliseconds(300)
        mapper.settleTimeout = .milliseconds(500)
        mapper.arrivalTimeout = .milliseconds(20)
        return mapper
    }

    @Test func promptAsksForReadOnlyJSON() {
        let prompt = WalyDevelopment.mapFlowsPrompt
        #expect(prompt.contains("Only read files"))
        #expect(prompt.contains("JSON only"))
        #expect(prompt.contains("samplePath"))
        #expect(prompt.contains("at most 4 flows"))
    }

    @Test func statusTextShowsReadingThenThePageCount() {
        #expect(SiteFlowMapper.statusText(nil) == nil)
        #expect(SiteFlowMapper.statusText(.reading) == "Reading your code…")
        #expect(SiteFlowMapper.statusText(.saving(pages: 7)) == "Reading your code… 7 pages")
        #expect(SiteFlowMapper.statusText(.saving(pages: 1)) == "Reading your code… 1 page")
    }

    @Test func readsApprovesReadOnlyStepsParsesAndSaves() async throws {
        let (frame, commander) = makeFrame()
        frame.updateStream(try stream())
        let working = try stream(messages: [request], stars: [[
            "id": mapStar, "sourceMessageId": "map-request", "title": "Map pages", "status": "needs_you",
            "createdAt": date, "build": ["approval": ["id": "a1", "summary": "[local path] -lc \"cat package.json\""]],
        ]])
        let done = try stream(messages: [request], stars: [[
            "id": mapStar, "sourceMessageId": "map-request", "title": "Map pages", "status": "done",
            "createdAt": date, "build": ["step": "Completed", "reply": reply],
        ]])
        commander.onFrameCall = { [weak frame] body in
            if body.contains(".post(") { frame?.updateStream(working) }
            if body.contains(".answerBuildApproval") { frame?.updateStream(done) }
        }
        commander.stringReplies = ["saved"]
        let mapper = fastMapper()
        var failed = false
        mapper.onFailure = { failed = true }
        await mapper.run(starID: siteStar, frame: frame, fresh: true)
        #expect(!failed)
        #expect(commander.calls.contains { $0.body.contains(".answerBuildApproval") })
        let save = try #require(commander.stringCalls.first)
        #expect(save.body.contains("saveSiteFlows"))
        #expect(save.arguments["roomId"] as? String == "main")
        #expect(save.arguments["starId"] as? String == siteStar)
        let json = try #require(save.arguments["flowsJSON"] as? String)
        #expect(json.contains(#""key":"/products/[id]""#))
        #expect(mapper.phase(for: siteStar) == nil)
    }

    @Test func anUnreadableReplyReportsFailureAndSavesNothing() async throws {
        let (frame, commander) = makeFrame()
        frame.updateStream(try stream(messages: [request], stars: [[
            "id": mapStar, "sourceMessageId": "map-request", "title": "Map pages", "status": "done",
            "createdAt": date, "build": ["step": "Completed", "reply": "This repo has a few pages."],
        ]]))
        let mapper = fastMapper()
        var failures = 0
        mapper.onFailure = { failures += 1 }
        await mapper.run(starID: siteStar, frame: frame, fresh: false) // reuses the finished map Build
        #expect(failures == 1)
        #expect(commander.stringCalls.isEmpty)
        #expect(!commander.calls.contains { $0.body.contains(".post(") })
    }

    @Test func aStepThatChangesThingsIsNotApprovedAndFails() async throws {
        let (frame, commander) = makeFrame()
        frame.updateStream(try stream(messages: [request], stars: [[
            "id": mapStar, "sourceMessageId": "map-request", "title": "Map pages", "status": "needs_you",
            "createdAt": date, "build": ["approval": ["id": "a1", "summary": "[local path] -lc \"pnpm install\""]],
        ]]))
        let mapper = fastMapper()
        var failures = 0
        mapper.onFailure = { failures += 1 }
        await mapper.run(starID: siteStar, frame: frame, fresh: false)
        #expect(failures == 1)
        #expect(!commander.calls.contains { $0.body.contains(".answerBuildApproval") })
    }

    @Test func startIfNeededSkipsStarsThatAlreadyHaveAMap() async throws {
        let (frame, commander) = makeFrame()
        frame.updateStream(try stream(flows: [[
            "id": "33333333-3333-4333-8333-333333333333", "name": "Shopping", "kind": "site", "status": "ready",
            "starId": siteStar,
            "plan": ["screens": [["key": "/", "name": "Home", "role": "main", "from": NSNull(),
                                  "purpose": NSNull(), "samplePath": "/"]], "links": [] as [Any]],
        ]]))
        #expect(SiteFlowMapper.hasSiteFlows(try #require(frame.visibleStream), starID: siteStar.uppercased()))
        let mapper = fastMapper()
        mapper.startIfNeeded(starID: siteStar, frame: frame)
        for _ in 0..<20 { await Task.yield() }
        #expect(commander.calls.isEmpty)
        #expect(mapper.phase(for: siteStar) == nil)
    }

    @Test func startIfNeededRunsOncePerSession() async throws {
        let (frame, commander) = makeFrame()
        frame.updateStream(try stream())
        let mapper = fastMapper()
        mapper.startIfNeeded(starID: siteStar, frame: frame)
        mapper.startIfNeeded(starID: siteStar, frame: frame)
        let deadline = ContinuousClock.now + .seconds(2)
        while mapper.phase(for: siteStar) != nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(commander.calls.filter { $0.body.contains(".post(") }.count == 1)
        mapper.startIfNeeded(starID: siteStar, frame: frame)
        for _ in 0..<20 { await Task.yield() }
        #expect(commander.calls.filter { $0.body.contains(".post(") }.count == 1)
    }
}
```

- [ ] **Step 2: Run to verify they fail**

Run: `cd apps/mac && swift test --no-parallel --filter SiteFlowMapperTests`
Expected: FAIL to compile with "type 'WalyDevelopment' has no member 'mapFlowsPrompt'" and "cannot find 'SiteFlowMapper' in scope".

- [ ] **Step 3: Add the purpose and the prompt**

In `apps/mac/Sources/Orion/Workspace/Waly/WalyDevelopment.swift`, replace:

```swift
    /// What the setup Build is for: run the site, or just read the code and explain it.
    enum Purpose { case run, explain, canvas }
```

with:

```swift
    /// What the setup Build is for: run the site, read the code and explain it, show the site on
    /// Canvas, or read the code and map its pages into flows (`SiteFlowMapper`, in the background).
    enum Purpose { case run, explain, canvas, mapFlows }
```

Then replace:

```swift
    private static func prompt(for purpose: Purpose) -> String {
        purpose == .explain ? explanationPrompt : preparationPrompt
    }
```

with:

```swift
    /// Reads the linked repo and answers with its pages grouped into flows (spec 3a).
    /// `SiteFlowPlan.parse` reads the reply. The text must not change between runs:
    /// `preparationStar` finds an earlier map Build by this exact message.
    static let mapFlowsPrompt = """
    Read this linked repository's web app and map its pages for Orion's Canvas. Only read files: \
    do not change anything, install anything or run the project.
    Find every page a person can open (for example app/**/page.tsx, pages/**, or the router setup) \
    and the links and buttons that move between them. Group the pages into at most 4 flows a person \
    would follow, such as "Shopping" or "Account", with at most 12 pages each. In each flow, list the \
    main path first, in the order a person goes through it; the first page is where the flow starts. \
    Pages off the main path, such as errors or "Forgot password", are side pages: give each one a \
    "from" that is the route of the page it is reached from.
    Reply with JSON only, no other text, in exactly this shape:
    {"flows":[{"name":"Shopping","pages":[{"route":"/products/[id]","samplePath":"/products/gooseneck-kettle",\
    "name":"Product","role":"main","from":null}],"links":[{"from":"/","to":"/products/[id]","label":"View product"}]}]}
    "route" is the route as written in the code, with [param] for dynamic parts. "samplePath" is a real \
    path that opens the page: fill every [param] with a real value from the code or its data, or repeat \
    the route when it has no parameters. "role" is "main" or "side"; main pages have "from": null. \
    Every link's "from" and "to" are routes in the same flow, and "label" is the link or button text, \
    under 80 characters.
    """

    private static func prompt(for purpose: Purpose) -> String {
        switch purpose {
        case .explain: explanationPrompt
        case .mapFlows: mapFlowsPrompt
        case .run, .canvas: preparationPrompt
        }
    }
```

In `apps/mac/Sources/Orion/Workspace/Waly/WalyController.swift`, inside `func resumeSetup(_ purpose: WalyDevelopment.Purpose)`, replace:

```swift
        case .canvas:
            guard let onRunSiteOnCanvas else { return }
            beginSetup(onRunSiteOnCanvas)
        }
```

with:

```swift
        case .canvas:
            guard let onRunSiteOnCanvas else { return }
            beginSetup(onRunSiteOnCanvas)
        case .mapFlows:
            // Mapping runs in the background (`SiteFlowMapper`) and never owns the bubble.
            break
        }
```

- [ ] **Step 4: Add `saveSiteFlows` and the mapper property to `FrameModel`**

In `apps/mac/Sources/Orion/Frame/FrameModel.swift`, replace:

```swift
    let buildPreview = BuildPreview()
```

with:

```swift
    let buildPreview = BuildPreview()
    /// Reads a GitHub site's code into flows in the background (Canvas prototype flows, Part 3).
    let siteFlowMapper = SiteFlowMapper()
```

Then find the line `    func openBuildInBrowser(_ starID: String) async {` and insert directly **above** it:

```swift
    /// Saves the site map a Build read for one Star. True only when the page says it saved.
    func saveSiteFlows(roomID: String, starID: String, flowsJSON: String) async -> Bool {
        guard visibleStream?.roomID == roomID, let commander else { return false }
        let status = await commander.callString(
            """
            const stream = window.__orionStream;
            if (!stream?.saveSiteFlows) return null;
            const result = await stream.saveSiteFlows({ roomId, starId, flows: JSON.parse(flowsJSON) });
            return result?.status ?? null;
            """,
            arguments: ["roomId": roomID, "starId": starID, "flowsJSON": flowsJSON]
        )
        return status == "saved"
    }

```

- [ ] **Step 5: Write the mapper**

```swift
// apps/mac/Sources/Orion/Canvas/SiteFlows/SiteFlowMapper.swift
import Foundation
import Observation
import OrionAppCore

/// Reads a linked site's code into flows, in the background. It sends the map prompt as a
/// read-only Build, answers read-only approvals the way the explain path does, parses the reply
/// and saves it through `saveSiteFlows`. The stream then brings the flows back, and Canvas swaps
/// the Star area for flow cards. It never touches Waly's setup bubble. A failure calls `onFailure`.
@MainActor
@Observable
final class SiteFlowMapper {
    enum Phase: Equatable { case reading, saving(pages: Int) }

    private(set) var phases: [String: Phase] = [:]
    @ObservationIgnored private var attempted: Set<String> = []
    @ObservationIgnored var onFailure: (@MainActor () -> Void)?
    @ObservationIgnored var pollInterval: Duration = .milliseconds(500)
    /// How long to wait for the sent map request to show up as a Star.
    @ObservationIgnored var starTimeout: Duration = .seconds(45)
    /// How long the map Build may take. Reading a big repo is slower than explaining it.
    @ObservationIgnored var settleTimeout: Duration = .seconds(600)
    /// How long "Reading your code… N pages" stays while the saved flows come back in the stream.
    @ObservationIgnored var arrivalTimeout: Duration = .seconds(30)

    func phase(for starID: String) -> Phase? { phases[starID.lowercased()] }

    static func statusText(_ phase: Phase?) -> String? {
        switch phase {
        case nil: nil
        case .reading: "Reading your code…"
        case .saving(let pages): "Reading your code… \(pages) \(pages == 1 ? "page" : "pages")"
        }
    }

    static func hasSiteFlows(_ stream: StreamSnapshot, starID: String) -> Bool {
        let star = starID.lowercased()
        return stream.flows.contains { $0.kind == .site && $0.starID?.lowercased() == star }
    }

    /// The first time this app session sees the Star's site on Canvas, if the Star has no map yet.
    func startIfNeeded(starID: String, frame: FrameModel) {
        let key = starID.lowercased()
        guard !attempted.contains(key), phases[key] == nil, let stream = frame.visibleStream,
              stream.buildCodeName != nil, !Self.hasSiteFlows(stream, starID: starID) else { return }
        attempted.insert(key)
        Task { await self.run(starID: starID, frame: frame, fresh: false) }
    }

    /// "Refresh map": always a new map Build.
    func refresh(starID: String, frame: FrameModel) {
        let key = starID.lowercased()
        guard phases[key] == nil else { return }
        attempted.insert(key)
        Task { await self.run(starID: starID, frame: frame, fresh: true) }
    }

    /// `fresh` false reuses an earlier map Build in this project (stuck ones excepted).
    func run(starID: String, frame: FrameModel, fresh: Bool) async {
        let key = starID.lowercased()
        guard phases[key] == nil, let stream = frame.visibleStream else { return }
        let room = stream.roomID
        phases[key] = .reading
        defer { phases[key] = nil }
        func current() -> Bool { !Task.isCancelled && frame.visibleStream?.roomID == room }
        let prompt = WalyDevelopment.mapFlowsPrompt

        var mapStar = fresh ? nil : WalyDevelopment.preparationStar(in: stream, prompt: prompt)
        if mapStar?.status == .stuck { mapStar = nil }
        if mapStar == nil {
            let known = Set(stream.messages.map(\.id))
            guard await frame.sendStream(prompt, provider: nil, model: nil, build: true) else {
                frame.errorMessage = nil
                return fail(current())
            }
            mapStar = await wait(for: starTimeout, while: current) {
                frame.visibleStream.flatMap { WalyDevelopment.preparationStar(in: $0, prompt: prompt, excluding: known) }
            }
        }
        guard let mapStarID = mapStar?.id else { return fail(current()) }

        var answered: Set<String> = []
        let finished = await wait(for: settleTimeout, while: current) { () -> StreamStar? in
            guard let star = frame.visibleStream?.stars.first(where: { $0.id == mapStarID }) else { return nil }
            if let approval = star.build?.approval {
                // Only steps that read files are answered for the person. Anything else ends the map.
                guard WalyApproval.read(approval.summary).isSafeToAutoApprove else { return star }
                if answered.insert(approval.id).inserted {
                    Task { @MainActor in
                        if await !frame.answerBuildApproval(starID: mapStarID, requestID: approval.id, approve: true) {
                            frame.errorMessage = nil
                        }
                    }
                }
                return nil
            }
            return star.status == .working ? nil : star
        }
        guard current() else { return }
        guard let finished, finished.status == .done, finished.build?.approval == nil,
              let plan = SiteFlowPlan.parse(reply: finished.build?.reply), let json = plan.wireJSON() else {
            return fail(true)
        }
        phases[key] = .saving(pages: plan.pageCount)
        guard await frame.saveSiteFlows(roomID: room, starID: starID, flowsJSON: json) else { return fail(current()) }
        _ = await wait(for: arrivalTimeout, while: current) { () -> Bool? in
            guard let stream = frame.visibleStream, Self.hasSiteFlows(stream, starID: starID) else { return nil }
            return true
        }
    }

    /// Only reports when the person is still in the room the map was for.
    private func fail(_ stillHere: Bool) {
        guard stillHere else { return }
        onFailure?()
    }

    private func wait<T>(for duration: Duration, while current: () -> Bool, read: () -> T?) async -> T? {
        let deadline = ContinuousClock.now + duration
        while current() && ContinuousClock.now < deadline {
            if let result = read() { return result }
            try? await Task.sleep(for: pollInterval)
        }
        return nil
    }
}
```

- [ ] **Step 6: Show the failure in Waly's bubble**

In `apps/mac/Sources/Orion/Workspace/WorkspaceScreen.swift`, inside `.onAppear {`, find the line:

```swift
            controller.onSend = { [weak controller] transcript, strokes in
```

and insert directly **above** it:

```swift
            frame.siteFlowMapper.onFailure = { [weak controller] in
                controller?.say(.init(text: "I couldn't map this site's pages", style: .bubble))
            }
```

- [ ] **Step 7: Run the tests**

Run: `cd apps/mac && swift test --no-parallel --filter SiteFlowMapperTests`
Expected: PASS (7 tests).

Run: `cd apps/mac && swift test --no-parallel --filter FrameModelTests`
Expected: PASS. Nothing in the existing setup paths changed.

- [ ] **Step 8: Commit**

```bash
git add apps/mac/Sources/Orion/Canvas/SiteFlows/SiteFlowMapper.swift apps/mac/Sources/Orion/Workspace/Waly/WalyDevelopment.swift apps/mac/Sources/Orion/Workspace/Waly/WalyController.swift apps/mac/Sources/Orion/Frame/FrameModel.swift apps/mac/Sources/Orion/Workspace/WorkspaceScreen.swift apps/mac/Tests/OrionTests/SiteFlowMapperTests.swift
git commit -m "Mac: read a linked site's code into flows in the background

Co-Authored-By: <your model name> <noreply@anthropic.com>"
```

---

### Task 6: `FlowCardSiteContent` — live page, snapshots, address bar — after Tasks 2, 4, 5 and Part 1's 1f

**Files:**
- Modify: `apps/mac/Sources/Orion/Project/CanvasLivePreview.swift`
- Create: `apps/mac/Sources/Orion/Canvas/SiteFlows/SiteFlowSession.swift`
- Replace: the file that declares `struct FlowCardSiteContent` (Part 1's placeholder; assumed `apps/mac/Sources/Orion/Canvas/Flows/FlowCardSiteContent.swift`. Find it with `grep -rln "struct FlowCardSiteContent" apps/mac/Sources`)
- Test: `apps/mac/Tests/OrionTests/SiteFlowSessionTests.swift`

**Interfaces:**
- Consumes:
  - `SiteRouteMatcher.match(path:routes:)` (Task 2).
  - `SiteSnapshots.shared`, `.image(starID:path:)` and `.load(starID:base:path:)` (Task 4).
  - `FrameModel.siteFlowMapper`, `SiteFlowMapper.refresh(starID:frame:)` and `.phase(for:)` (Task 5).
  - `PrototypeFlow` (Part 1): `id`, `name`, `kind`, `main: [Node]`, `side: [SideNode]`, with `Node.key`, `Node.name` and `Node.samplePath`.
  - `StreamFlow` (Part 1) and `frame.buildPreview.runningURL(for:)` / `.start(_:)` (existing).
  - `starPreviewHidesPage(_:)` (existing, `StarPreviewLayer.swift`).
- Produces:
  - `CanvasLivePreview` gains optional `initialPath: String?`, `pathRequest: CanvasLivePreview.PathRequest?` and `onPath: (@MainActor (String) -> Void)?`. Existing call sites are unchanged.
  - `SiteFlowSession.shared`:
    - `markPlayed(flowID:starID:)`
    - `liveFlowID(starID:siteFlowIDs:) -> String?`
    - `notePath(_:starID:)`
    - `path(starID:) -> String?`
    - `currentRoute(starID:routes:) -> String?`. Part 1's expanded map uses this to outline the current page (Assumption 5).
  - `FlowCardSiteContent` with the init in Assumption 2.

- [ ] **Step 1: Write the failing session test**

```swift
// apps/mac/Tests/OrionTests/SiteFlowSessionTests.swift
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
```

Run: `cd apps/mac && swift test --no-parallel --filter SiteFlowSessionTests`
Expected: FAIL to compile with "cannot find 'SiteFlowSession' in scope".

- [ ] **Step 2: Write the session**

```swift
// apps/mac/Sources/Orion/Canvas/SiteFlows/SiteFlowSession.swift
import Foundation
import Observation
import OrionAppCore

/// Which GitHub flow card runs the live site for each Star, and which page that site is on.
/// Only one card per Star is live, to keep the Mac fast. The others show pictures.
@MainActor
@Observable
final class SiteFlowSession {
    static let shared = SiteFlowSession()

    private(set) var lastPlayed: [String: String] = [:]
    private(set) var paths: [String: String] = [:]

    func markPlayed(flowID: String, starID: String) {
        lastPlayed[starID.lowercased()] = flowID.lowercased()
    }

    /// The card last played, or the Star's first flow before any card was played.
    func liveFlowID(starID: String, siteFlowIDs: [String]) -> String? {
        let ids = siteFlowIDs.map { $0.lowercased() }
        if let played = lastPlayed[starID.lowercased()], ids.contains(played) { return played }
        return ids.first
    }

    func notePath(_ path: String, starID: String) { paths[starID.lowercased()] = path }

    func path(starID: String) -> String? { paths[starID.lowercased()] }

    /// The route (node key) the live page is on, among `routes`. Expanded site maps outline it.
    func currentRoute(starID: String, routes: [String]) -> String? {
        path(starID: starID).flatMap { SiteRouteMatcher.match(path: $0, routes: routes) }
    }
}
```

Run: `cd apps/mac && swift test --no-parallel --filter SiteFlowSessionTests`
Expected: PASS (2 tests).

- [ ] **Step 3: Teach `CanvasLivePreview` to start on, move to, and report a path**

In `apps/mac/Sources/Orion/Project/CanvasLivePreview.swift`:

(a) Replace:

```swift
    let url: URL
    let editing: Bool
    let textEditable: Bool
    let resizable: Bool
    var circle: CircleAnchor? = nil
    let onMessage: @MainActor (PreviewMessage) -> Void

    func makeCoordinator() -> Navigation {
        Navigation(origin: url, editing: editing, textEditable: textEditable, resizable: resizable,
                   circle: circle, onMessage: onMessage)
    }
```

with:

```swift
    /// Ask the page to go to `path`. A new request (new `id`) moves it even to the same path again.
    struct PathRequest: Equatable {
        let path: String
        let id = UUID()
    }

    let url: URL
    let editing: Bool
    let textEditable: Bool
    let resizable: Bool
    var circle: CircleAnchor? = nil
    /// Where the page opens, relative to `url` (flow cards open a page's sample path).
    var initialPath: String? = nil
    var pathRequest: PathRequest? = nil
    /// The page's path after every navigation, client-side ones included.
    var onPath: (@MainActor (String) -> Void)? = nil
    let onMessage: @MainActor (PreviewMessage) -> Void

    func makeCoordinator() -> Navigation {
        Navigation(origin: url, editing: editing, textEditable: textEditable, resizable: resizable,
                   circle: circle, onMessage: onMessage)
    }
```

(b) In `makeNSView`, replace:

```swift
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = coordinator
        coordinator.webView = view
        view.load(URLRequest(url: url))
        return view
```

with:

```swift
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = coordinator
        coordinator.webView = view
        coordinator.onPath = onPath
        coordinator.lastPathRequestID = pathRequest?.id
        coordinator.pathObservation = view.observe(\.url, options: [.new]) { [weak coordinator] view, _ in
            MainActor.assumeIsolated {
                guard let path = view.url?.path(percentEncoded: false), !path.isEmpty else { return }
                coordinator?.onPath?(path)
            }
        }
        let start = initialPath.flatMap { PageRoute.url(base: url, route: $0) } ?? url
        view.load(URLRequest(url: start))
        return view
```

(c) In `updateNSView`, replace:

```swift
        coordinator.webView = view
        coordinator.onMessage = onMessage
```

with:

```swift
        coordinator.webView = view
        coordinator.onMessage = onMessage
        coordinator.onPath = onPath
        if let pathRequest, pathRequest.id != coordinator.lastPathRequestID {
            coordinator.lastPathRequestID = pathRequest.id
            coordinator.open(route: pathRequest.path, values: [:])
        }
```

(d) In `dismantleNSView`, replace:

```swift
        view.configuration.userContentController.removeScriptMessageHandler(forName: "orionPreview")
        coordinator.detach()
```

with:

```swift
        view.configuration.userContentController.removeScriptMessageHandler(forName: "orionPreview")
        coordinator.pathObservation?.invalidate()
        coordinator.pathObservation = nil
        coordinator.detach()
```

(e) In `final class Navigation`, replace:

```swift
        var onMessage: @MainActor (PreviewMessage) -> Void
        weak var webView: WKWebView?
```

with:

```swift
        var onMessage: @MainActor (PreviewMessage) -> Void
        var onPath: (@MainActor (String) -> Void)?
        var lastPathRequestID: UUID?
        var pathObservation: NSKeyValueObservation?
        weak var webView: WKWebView?
```

Run: `cd apps/mac && swift build`
Expected: Build succeeds. The three existing `CanvasLivePreview(` call sites compile unchanged.

- [ ] **Step 4: Replace Part 1's placeholder with the real view**

Find the file with `grep -rln "struct FlowCardSiteContent" apps/mac/Sources`. Replace its **entire contents** with the code below. If Part 1's placeholder init differs from Assumption 2, stop and report it. Don't invent a different init.

```swift
import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The folded content of a GitHub flow card. The card last played (or the Star's first flow) runs
/// the live site at the shown page's sample path. The others show a cached picture of that page.
/// A small address bar shows the page's path, "on <page>", and Refresh map.
struct FlowCardSiteContent: View {
    let flow: PrototypeFlow
    let starID: String
    let shownKey: String?
    let isPlaying: Bool
    let viewSize: CGSize
    let zoom: Double
    let frame: FrameModel

    @State private var pathRequest: CanvasLivePreview.PathRequest?
    @Environment(\.colorScheme) private var scheme

    private var session: SiteFlowSession { .shared }
    private var snapshots: SiteSnapshots { .shared }
    private var barHeight: CGFloat { OrionSpacing.xl }

    private var nodes: [PrototypeFlow.Node] { flow.main + flow.side.map(\.node) }
    private var shown: PrototypeFlow.Node? { nodes.first { $0.key == shownKey } ?? flow.main.first }
    private var samplePath: String { shown?.samplePath ?? "/" }
    private var previewURL: URL? { frame.buildPreview.runningURL(for: starID) }

    private var siteFlowIDs: [String] {
        let star = starID.lowercased()
        return frame.visibleStream?.flows
            .filter { $0.kind == .site && $0.starID?.lowercased() == star }
            .map(\.id) ?? []
    }

    private var isLive: Bool {
        previewURL != nil && session.liveFlowID(starID: starID, siteFlowIDs: siteFlowIDs) == flow.id.lowercased()
    }

    private var displayPath: String { isLive ? session.path(starID: starID) ?? samplePath : samplePath }

    private var pageName: String? {
        guard isLive else { return shown?.name }
        let route = SiteRouteMatcher.match(path: displayPath, routes: nodes.map(\.key))
        return nodes.first { $0.key == route }?.name
    }

    private var pageSize: CGSize {
        CGSize(width: viewSize.width, height: max(viewSize.height - barHeight, 0))
    }

    private var tooSmall: Bool { starPreviewHidesPage(CGRect(origin: .zero, size: viewSize)) }

    var body: some View {
        Group {
            if tooSmall {
                Text(shown?.name ?? flow.name)
                    .font(OrionFont.ui(size: 13, weight: .semibold))
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .frame(width: viewSize.width, height: viewSize.height)
            } else {
                VStack(spacing: 0) {
                    addressBar
                    page.frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
                }
            }
        }
        .frame(width: viewSize.width, height: viewSize.height, alignment: .topLeading)
        .clipShape(.rect(cornerRadius: OrionRadius.small))
        .onChange(of: isPlaying, initial: true) { _, playing in
            if playing { session.markPlayed(flowID: flow.id, starID: starID) }
        }
        .onChange(of: shownKey) { _, _ in
            // A node clicked in the full flow: move the live page there.
            pathRequest = CanvasLivePreview.PathRequest(path: samplePath)
        }
        .task(id: isPlaying) {
            // ▶ while the site isn't running starts it, the same way the Star area does.
            guard isPlaying, previewURL == nil else { return }
            _ = await frame.buildPreview.start(starID)
        }
        .task(id: snapshotKey) {
            guard !isLive, let base = previewURL else { return }
            await snapshots.load(starID: starID, base: base, path: samplePath)
        }
    }

    private var snapshotKey: String {
        [flow.id, samplePath, previewURL?.absoluteString ?? "", isLive ? "live" : "still"].joined(separator: "|")
    }

    @ViewBuilder
    private var page: some View {
        if isLive, let base = previewURL {
            let scale = max(CGFloat(zoom), 0.01)
            CanvasLivePreview(
                url: base, editing: false, textEditable: false, resizable: false, circle: nil,
                initialPath: samplePath, pathRequest: pathRequest,
                onPath: { path in session.notePath(path, starID: starID) }
            ) { _ in }
                .frame(width: pageSize.width / scale, height: pageSize.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
                .clipped()
                .allowsHitTesting(isPlaying)
                .id(base)
        } else if let image = snapshots.image(starID: starID, path: samplePath) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: pageSize.width, height: pageSize.height, alignment: .top)
                .clipped()
                .allowsHitTesting(false)
        } else {
            VStack(spacing: OrionSpacing.xxs) {
                Text(shown?.name ?? flow.name)
                    .font(OrionFont.ui(size: 15, weight: .semibold))
                    .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
                Text(previewURL == nil ? "Press ▶ to open the site" : "Taking a picture…")
                    .font(OrionFont.ui(size: 13))
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            }
            .frame(width: pageSize.width, height: pageSize.height)
            .background(OrionColorRole.surface.resolve(in: scheme))
            .allowsHitTesting(false)
        }
    }

    private var addressBar: some View {
        HStack(spacing: OrionSpacing.xs) {
            OrionIconView(.globe)
            Text(displayPath)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
            if let pageName {
                Text("on \(pageName)")
                    .lineLimit(1)
            }
            Spacer(minLength: OrionSpacing.xs)
            Button(action: refreshMap) {
                OrionIconView(.arrowClockwise)
                    .frame(width: barHeight, height: barHeight)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(frame.siteFlowMapper.phase(for: starID) != nil)
            .help("Refresh map")
            .accessibilityLabel("Refresh map")
        }
        .font(OrionFont.ui(size: 12))
        .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
        .padding(.horizontal, OrionSpacing.xs)
        .frame(width: viewSize.width, height: barHeight)
        .background(WorkspaceChrome.surface(in: scheme))
    }

    private func refreshMap() {
        snapshots.forget(starID: starID)
        frame.siteFlowMapper.refresh(starID: starID, frame: frame)
    }
}
```

- [ ] **Step 5: Build and run the related suites**

Run: `cd apps/mac && swift build`
Expected: Build succeeds with no warnings in the touched files.

Run: `cd apps/mac && swift test --no-parallel --filter SiteFlowSessionTests`
Expected: PASS.

Run: `cd apps/mac && swift test --no-parallel --filter PreviewEditorTests`
Expected: PASS. `CanvasLivePreview` still behaves the same for Star areas.

- [ ] **Step 6: Self-check the Swift rules**

Run: `grep -nE '!\)|!\.|try!|fatalError|print\(|AnyView' apps/mac/Sources/Orion/Canvas/SiteFlows/*.swift "$(grep -rln 'struct FlowCardSiteContent' apps/mac/Sources)"`
Expected: no matches, except `!` used as boolean negation (for example `!isLive`).

- [ ] **Step 7: Commit**

```bash
git add apps/mac/Sources/Orion/Project/CanvasLivePreview.swift apps/mac/Sources/Orion/Canvas/SiteFlows/SiteFlowSession.swift apps/mac/Tests/OrionTests/SiteFlowSessionTests.swift "$(grep -rln 'struct FlowCardSiteContent' apps/mac/Sources)"
git commit -m "Mac: GitHub flow cards run the live site or show its pictures

Co-Authored-By: <your model name> <noreply@anthropic.com>"
```

---

### Task 7: Replace the Star area with flow cards, auto-start the map, "Reading your code…" — after Task 5 and Part 1's 1f/1g

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/SiteFlowPlacement.swift`
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/SiteFlowPlacementTests.swift`
- Modify: `apps/mac/Sources/Orion/Canvas/NativeCanvas.swift` (`NativeCanvasHost`)
- Modify: `apps/mac/Sources/Orion/Canvas/Live/StarPreviewLayer.swift` (`StarAreaPreview`, `PlacedStarPreview`)

**Interfaces:**
- Consumes:
  - From Part 1: `BoardFactory.flowCard(flowID:rect:ids:)` and `BoardFactory.flowID(fromLink:)` (Assumption 3), plus `StreamSnapshot.flows`.
  - From Task 5: `FrameModel.siteFlowMapper`, `SiteFlowMapper.startIfNeeded(starID:frame:)`, `.phase(for:)` and `SiteFlowMapper.statusText(_:)`.
  - Existing: `starSectionTaskID(_:)`, `BoardGeometry.box(of:)` / `.bounds(of:)` and `BoardCamera.fitting(_:in:maxZoom:)`.
- Produces:
  - `public enum SiteFlowPlacement` with:
    - `cardSize` (1280×800) and `gap` (80)
    - `cards(flowIDs: [String], elements: [BoardElement]) -> [BoardElement]`
    - `place(starID: String, flowIDs: [String], elements: [BoardElement], ids: BoardIDs) -> [BoardElement]?`. It returns nil when every flow already has a card.

- [ ] **Step 1: Write the failing placement test**

```swift
// apps/mac/Tests/OrionAppCoreTests/Canvas/SiteFlowPlacementTests.swift
import CoreGraphics
import Testing
@testable import OrionAppCore

struct SiteFlowPlacementTests {
    private let star = "11111111-1111-4111-8111-111111111111"
    private let shopping = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    private let account = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
    private let ids = BoardIDs.counting(now: 1)

    private func section() -> BoardElement {
        BoardFactory.frame(rect: CGRect(x: 100, y: 50, width: 960, height: 640), name: "Shop", ids: ids)
            .copy(id: "star-section-" + star)
    }

    private func box(_ x: Double, _ y: Double, id: String) -> BoardElement {
        BoardFactory.shape(.rectangle, rect: CGRect(x: x, y: y, width: 100, height: 100), style: BoardStyle(), ids: ids)
            .copy(id: id)
    }

    private func card(_ flowID: String, in elements: [BoardElement]) -> BoardElement? {
        elements.first { !$0.isDeleted && BoardFactory.flowID(fromLink: $0.link) == flowID }
    }

    @Test func replacesTheStarAreaInPlaceAndShiftsWhatIsRightOfIt() throws {
        let child = { () -> BoardElement in
            var element = box(200, 100, id: "child")
            element.frameID = "star-section-" + star
            return element
        }()
        let elements = [section(), child, box(1200, 100, id: "right"), box(1200, 2000, id: "below"), box(-500, 100, id: "left")]
        let next = try #require(SiteFlowPlacement.place(starID: star.uppercased(), flowIDs: [shopping, account],
                                                        elements: elements, ids: ids))
        #expect(next.first { $0.id == "star-section-" + star }?.isDeleted == true)
        #expect(next.first { $0.id == "child" }?.frameID == nil)
        let first = try #require(card(shopping, in: next))
        let second = try #require(card(account, in: next))
        #expect(BoardGeometry.box(of: first) == CGRect(x: 100, y: 50, width: 1280, height: 800))
        #expect(BoardGeometry.box(of: second) == CGRect(x: 1460, y: 50, width: 1280, height: 800))
        // The cards end at 2740; the area ended at 1060, so things to its right move 1680.
        #expect(next.first { $0.id == "right" }?.x == 2880)
        #expect(next.first { $0.id == "below" }?.x == 1200)
        #expect(next.first { $0.id == "left" }?.x == -500)
        #expect(SiteFlowPlacement.place(starID: star, flowIDs: [shopping, account], elements: next, ids: ids) == nil)
    }

    @Test func aNewFlowGoesRightOfTheStarsOtherCards() throws {
        let first = try #require(SiteFlowPlacement.place(starID: star, flowIDs: [shopping], elements: [section()], ids: ids))
        let next = try #require(SiteFlowPlacement.place(starID: star, flowIDs: [shopping, account], elements: first, ids: ids))
        let added = try #require(card(account, in: next))
        #expect(BoardGeometry.box(of: added) == CGRect(x: 1460, y: 50, width: 1280, height: 800))
        #expect(SiteFlowPlacement.cards(flowIDs: [shopping, account], elements: next).count == 2)
    }

    @Test func withNoStarAreaCardsGoRightOfEverything() throws {
        let next = try #require(SiteFlowPlacement.place(starID: star, flowIDs: [shopping],
                                                        elements: [box(0, 0, id: "a")], ids: ids))
        let added = try #require(card(shopping, in: next))
        #expect(BoardGeometry.box(of: added).minX == 180)
        #expect(BoardGeometry.box(of: added).minY == 0)
    }
}
```

Run: `cd apps/mac && swift test --no-parallel --filter SiteFlowPlacementTests`
Expected: FAIL to compile with "cannot find 'SiteFlowPlacement' in scope".

- [ ] **Step 2: Write the placement**

```swift
// apps/mac/Sources/OrionAppCore/Canvas/SiteFlowPlacement.swift
import CoreGraphics
import Foundation

/// Where a GitHub site's flow cards go: in the same place as its Star area, left to right
/// (spec 3b). The area is removed, and things to its right that overlap the cards' rows move
/// right by the width gained, like expanding a flow card.
public enum SiteFlowPlacement {
    /// Same size as a site page picture, so snapshots fill the card.
    public static let cardSize = CGSize(width: 1280, height: 800)
    public static let gap = 80.0

    /// Live flow cards for any of `flowIDs`.
    public static func cards(flowIDs: [String], elements: [BoardElement]) -> [BoardElement] {
        let wanted = Set(flowIDs.map { $0.lowercased() })
        return elements.filter { element in
            guard !element.isDeleted, element.kind == .embeddable,
                  let id = BoardFactory.flowID(fromLink: element.link) else { return false }
            return wanted.contains(id)
        }
    }

    /// The board with a card for every flow in `flowIDs`, or nil when they all have one.
    public static func place(starID: String, flowIDs: [String], elements: [BoardElement], ids: BoardIDs) -> [BoardElement]? {
        let existing = cards(flowIDs: flowIDs, elements: elements)
        let present = Set(existing.compactMap { BoardFactory.flowID(fromLink: $0.link) })
        var missing: [String] = []
        for id in flowIDs.map({ $0.lowercased() }) where !present.contains(id) && !missing.contains(id) {
            missing.append(id)
        }
        guard !missing.isEmpty else { return nil }

        var next = elements
        let sectionID = "star-section-" + starID.lowercased()
        let origin: CGPoint
        let oldRight: Double?
        var spanTop: Double
        var spanBottom: Double
        if let index = next.firstIndex(where: { $0.id.lowercased() == sectionID && $0.kind == .frame && !$0.isDeleted }) {
            let area = BoardGeometry.box(of: next[index])
            origin = area.origin
            oldRight = area.maxX
            spanTop = area.minY
            spanBottom = area.maxY
            next[index].isDeleted = true
            // Drawings inside the area stay where they are, no longer clipped by a deleted frame.
            for child in next.indices where next[child].frameID?.lowercased() == sectionID {
                next[child].frameID = nil
            }
        } else if let last = existing.map(BoardGeometry.box(of:)).max(by: { $0.maxX < $1.maxX }) {
            origin = CGPoint(x: last.maxX + gap, y: last.minY)
            oldRight = last.maxX
            spanTop = last.minY
            spanBottom = last.maxY
        } else {
            let right = BoardGeometry.bounds(of: elements.filter { !$0.isDeleted })?.maxX
            origin = CGPoint(x: Double(right ?? -gap) + gap, y: 0)
            oldRight = nil
            spanTop = 0
            spanBottom = 0
        }

        let count = Double(missing.count)
        let width = count * cardSize.width + (count - 1) * gap
        let newRight = origin.x + width
        spanTop = min(spanTop, origin.y)
        spanBottom = max(spanBottom, origin.y + cardSize.height)
        if let oldRight {
            let shift = oldRight == origin.x - gap ? width + gap : newRight - oldRight
            if shift > 0 {
                for index in next.indices where !next[index].isDeleted {
                    let box = BoardGeometry.box(of: next[index])
                    guard box.minX >= oldRight, box.maxY > spanTop, box.minY < spanBottom else { continue }
                    next[index].x += shift
                }
            }
        }
        for (offset, flowID) in missing.enumerated() {
            let x = origin.x + Double(offset) * (cardSize.width + gap)
            next.append(BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: x, y: origin.y, width: cardSize.width,
                                                                          height: cardSize.height), ids: ids))
        }
        return next
    }
}
```

Run: `cd apps/mac && swift test --no-parallel --filter SiteFlowPlacementTests`
Expected: PASS (3 tests).

- [ ] **Step 3: Place site cards and auto-start the map in `NativeCanvasHost`**

In `apps/mac/Sources/Orion/Canvas/NativeCanvas.swift`:

(a) Find the line:

```swift
            .onChange(of: designKey(for: store), initial: true) { placeMissingDesigns(in: store) }
```

and insert directly **below** it:

```swift
            .onChange(of: siteFlowKey(for: store), initial: true) { placeSiteFlows(in: store) }
```

(b) Find the line `    /// Changes when a new focus is asked for, and when the board finishes loading and its first fit.` and insert directly **above** it:

```swift
    /// Changes when a Star's site flows arrive, or a Star area's site starts running.
    private func siteFlowKey(for store: BoardStore) -> String {
        let flows = frame.visibleStream?.flows
            .filter { $0.kind == .site }
            .map { "\($0.id):\($0.starID ?? "")" }
            .joined(separator: ",") ?? ""
        let running = frame.visibleStream?.stars
            .filter { frame.buildPreview.runningURL(for: $0.id) != nil }
            .map(\.id)
            .joined(separator: ",") ?? ""
        return "\(store.roomID)|\(store.load == .ready)|\(flows)|\(running)"
    }

    /// The first time a Star's site runs in its area, read its code into flows. Once a Star
    /// has site flows, its area is replaced in place by one card per flow.
    private func placeSiteFlows(in store: BoardStore) {
        guard store.load == .ready, store.canEdit, let stream = frame.visibleStream else { return }
        let sections = Set(store.elements.filter { $0.kind == .frame && !$0.isDeleted }.compactMap { starSectionTaskID($0.id) })
        for star in stream.stars where sections.contains(star.id.lowercased()) && frame.buildPreview.runningURL(for: star.id) != nil {
            frame.siteFlowMapper.startIfNeeded(starID: star.id, frame: frame)
        }
        let siteFlows = stream.flows.filter { $0.kind == .site }
        let stars = Set(siteFlows.compactMap { $0.starID?.lowercased() })
        for star in stars.sorted() {
            let ids = siteFlows.filter { $0.starID?.lowercased() == star }.map(\.id)
            guard let next = SiteFlowPlacement.place(starID: star, flowIDs: ids, elements: store.elements, ids: store.ids)
            else { continue }
            store.edit { $0 = next }
        }
    }

```

(c) In `private func focusStar(_ starID: String, in store: BoardStore)`, replace:

```swift
        guard UUID(uuidString: starID) != nil else { return }
        let sectionID = "star-section-" + starID.lowercased()
```

with:

```swift
        guard UUID(uuidString: starID) != nil else { return }
        // A mapped site lives in its flow cards, not its old area: fit those and don't add an area back.
        let star = starID.lowercased()
        let flowIDs = frame.visibleStream?.flows.filter { $0.kind == .site && $0.starID?.lowercased() == star }.map(\.id) ?? []
        if let cards = BoardGeometry.bounds(of: SiteFlowPlacement.cards(flowIDs: flowIDs, elements: store.elements)) {
            store.camera = BoardCamera.fitting(cards, in: store.viewSize, maxZoom: 1)
            return
        }
        let sectionID = "star-section-" + starID.lowercased()
```

- [ ] **Step 4: "Reading your code…" in the Star area header**

In `apps/mac/Sources/Orion/Canvas/Live/StarPreviewLayer.swift`:

(a) In `struct StarAreaPreview<Page: View>: View {`, replace:

```swift
struct StarAreaPreview<Page: View>: View {
    let title: String
    let page: CGRect
```

with:

```swift
struct StarAreaPreview<Page: View>: View {
    let title: String
    /// "Reading your code…" while the site's pages are being mapped into flows.
    var mapStatus: String? = nil
    let page: CGRect
```

(b) In its `header`, replace:

```swift
            if !title.isEmpty {
                Text(title)
                    .lineLimit(1)
                    .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
            }
            Spacer(minLength: OrionSpacing.xs)
```

with:

```swift
            if !title.isEmpty {
                Text(title)
                    .lineLimit(1)
                    .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
            }
            if let mapStatus {
                Text(mapStatus)
                    .font(OrionFont.ui(size: 12))
                    .lineLimit(1)
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            }
            Spacer(minLength: OrionSpacing.xs)
```

(c) In `PlacedStarPreview.body`, replace:

```swift
        StarAreaPreview(
            title: page.title,
            page: page.rect,
```

with:

```swift
        StarAreaPreview(
            title: page.title,
            mapStatus: SiteFlowMapper.statusText(frame.siteFlowMapper.phase(for: page.taskID)),
            page: page.rect,
```

- [ ] **Step 5: Build and test**

Run: `cd apps/mac && swift build`
Expected: Build succeeds.

Run: `cd apps/mac && swift test --no-parallel --filter SiteFlowPlacementTests`
Expected: PASS.

Run: `cd apps/mac && swift test --no-parallel --filter PreviewSizesTests`
Expected: PASS. Star areas still work.

- [ ] **Step 6: Check by hand on this Mac**

1. Link a GitHub repo and ask Waly to show the site on Canvas.
2. Check that the Star area header shows "Reading your code…" and then "Reading your code… N pages".
3. Check that the area becomes one card per flow, in the same place, left to right, and that things to its right moved over.
4. Check that the first card runs the live site and the others show pictures.
5. Press ▶ on another card. Check that it becomes the live one and the first shows a picture.
6. Click a link in the live page. Check that the address bar's path and "on <page>" follow it.
7. Open See full flow and click a node. Check that the card folds and the live page goes to that node's sample path.
8. Press Refresh map. Check that pictures are retaken.
9. Point the map at a repo with no web app. Check that Waly says "I couldn't map this site's pages" and the Star area stays.

- [ ] **Step 7: Commit**

```bash
git add apps/mac/Sources/OrionAppCore/Canvas/SiteFlowPlacement.swift apps/mac/Tests/OrionAppCoreTests/Canvas/SiteFlowPlacementTests.swift apps/mac/Sources/Orion/Canvas/NativeCanvas.swift apps/mac/Sources/Orion/Canvas/Live/StarPreviewLayer.swift
git commit -m "Mac: a mapped GitHub site's Star area becomes its flow cards

Co-Authored-By: <your model name> <noreply@anthropic.com>"
```

---

## Before the PR

Run the full suites once all three Parts are in:

- `cd apps/mac && swift test --no-parallel`
- `pnpm --filter @meld/web exec vitest run src/features/native src/features/design`

## Known limits (intentional, YAGNI)

- The map Build reads the linked repo's base branch, not the edits on the site Star's own worktree.
- The map Build shows up in the project's stream as its own Star, like "Explain this repo" does.
- Snapshots are kept in memory only. After an app restart, cards show "Press ▶ to open the site" until the site runs again.
- Edit preview (the pencil) stays on Star areas. Flow cards run the live site without the edit overlay.
- When Refresh map gives a flow a new id (Part 2 may replace rows), the old card is left for Part 1's orphan handling. See the contract additions below.
