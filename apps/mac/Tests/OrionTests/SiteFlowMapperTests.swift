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
        // The first snapshot reports the time zone, so the call list is not empty.
        #expect(!commander.calls.contains { $0.body.contains(".post(") })
        #expect(mapper.phase(for: siteStar) == nil)
    }

    @Test func startIfNeededRunsOncePerSession() async throws {
        let (frame, commander) = makeFrame()
        frame.updateStream(try stream())
        let mapper = fastMapper()
        mapper.startIfNeeded(starID: siteStar, frame: frame)
        mapper.startIfNeeded(starID: siteStar, frame: frame)
        // The map runs in a task that starts on the next wait, so phase is still nil here.
        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            let posted = commander.calls.contains { $0.body.contains(".post(") }
            if posted, mapper.phase(for: siteStar) == nil { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(commander.calls.filter { $0.body.contains(".post(") }.count == 1)
        mapper.startIfNeeded(starID: siteStar, frame: frame)
        for _ in 0..<20 { await Task.yield() }
        #expect(commander.calls.filter { $0.body.contains(".post(") }.count == 1)
    }
}
