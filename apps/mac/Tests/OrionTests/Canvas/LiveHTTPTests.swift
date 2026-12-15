import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct LiveHTTPTests {
    private let room = "e4000000-0000-4000-8000-000000000001"
    private let screen = "ds-e5000000-0000-4000-8000-000000000001"
    private let version = "e6000000-0000-4000-8000-000000000001"
    // GET live-screen with the versioned screen from live-screen-read.test.ts.
    private let record = #"{"status":"ok","versionId":"e6000000-0000-4000-8000-000000000001","screenId":"e5000000-0000-4000-8000-000000000001","legacy":false,"source":{"kind":"react","files":{"App.tsx":"export default () => <main/>"},"entry":"App.tsx"}}"#
    private let opened = #"{"status":"ok","session":"abc","document":"<main/>","kind":"react","files":{"App.tsx":"export default () => <main/>"},"entry":"App.tsx","editable":true}"#

    private func setup(_ send: @escaping (URLRequest) throws -> (Int, String)) throws -> (FrameModel, FakeFrameCommander) {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(FrameSnapshot(workspaceID: "ws", path: "/ws/rooms/\(room)", projects: [
            FrameProject(id: "p1", name: "Orion", icon: "rocket", color: "teal"),
        ], tabs: [FrameTab(id: room, projectID: "p1", name: "Main", createdAt: "1")], hasTasteUpdates: false))
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": room, "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
        ])))
        let base = try #require(URL(string: "https://orion.test:8443/dev/demo-sign-in"))
        frame.liveHTTP = CanvasHTTP(baseURL: base, cookies: {
            ["orion.test", "other.test"].compactMap {
                HTTPCookie(properties: [.domain: $0, .path: "/api/rooms", .name: "session", .value: $0])
            }
        }) { request in
            #expect(request.httpMethod == "GET")
            #expect(!request.httpShouldHandleCookies)
            #expect(request.value(forHTTPHeaderField: "Cookie") == "session=orion.test")
            let (status, body) = try send(request)
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            return (Data(body.utf8), response)
        }
        return (frame, commander)
    }

    @Test(arguments: [true, false])
    func opensWithUnchangedReply(documentless: Bool) async throws {
        let (frame, commander) = try setup { request in
            #expect(request.url?.absoluteString == "https://orion.test:8443/api/rooms/\(room)/live-screen/\(screen)")
            return (200, record)
        }
        commander.stringReplies = [screen, opened]
        let result = await frame.liveOpen(roomID: room, boardScreenID: screen, boardHTML: nil,
                                          versionID: version, urgent: true, external: true, documentless: documentless)
        #expect(result == LiveOpenResult.parse(opened))
        let input = try #require(commander.stringCalls.last?.arguments["input"] as? [String: Any])
        #expect(input["preRead"] as? String == record)
        #expect(input["runtime"] as? String == "external")
        #expect((input["documentless"] as? Bool == true) == documentless)
    }

    @Test(arguments: [404, 401, 500, 302, 200, nil] as [Int?])
    func failuresOpenWithoutReply(status: Int?) async throws {
        let (frame, commander) = try setup { _ in
            guard let status else { throw URLError(.notConnectedToInternet) }
            return (status, #"{"status":"error"}"#)
        }
        commander.stringReplies = [screen, opened]
        let result = await frame.liveOpen(roomID: room, boardScreenID: screen, boardHTML: nil)
        #expect(result == LiveOpenResult.parse(opened))
        let input = try #require(commander.stringCalls.last?.arguments["input"] as? [String: Any])
        #expect(input["preRead"] == nil)

        commander.stringReplies = [screen, nil]
        _ = await frame.liveOpenFlow(roomID: room, targets: [LiveWarmTarget(boardScreenID: screen, versionID: version)])
        let flow = try #require(commander.stringCalls.last?.arguments["input"] as? [String: Any])
        #expect(flow["preRead"] == nil)
    }

    @Test func refusesRedirects() async throws {
        let url = try #require(URL(string: "https://orion.test"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: nil))
        let redirect = URLRequest(url: try #require(URL(string: "https://other.test")))
        let task = URLSession.shared.dataTask(with: url)
        let next = await CanvasRedirectPolicy().urlSession(.shared, task: task, willPerformHTTPRedirection: response, newRequest: redirect)
        #expect(next == nil)
    }

    @Test func flowReadsOnlyMissingMembersInOrder() async throws {
        let other = "ds-e5000000-0000-4000-8000-000000000002"
        let second = record.replacingOccurrences(of: "000000000001", with: "000000000002")
        let batch = #"{"records":[\#(record),\#(second)]}"#
        let (frame, commander) = try setup { request in
            #expect(request.url?.absoluteString == "https://orion.test:8443/api/rooms/\(room)/live-flow?screens=\(screen),\(other)")
            return (200, batch)
        }
        let cached = CachedScreenDocument(runtimeHash: "hash", document: "page", kind: "html",
                                          files: ["index.html": "page"], entry: "index.html", editable: true)
        let targets = [LiveWarmTarget(boardScreenID: screen, versionID: version),
                       LiveWarmTarget(boardScreenID: "ds-\(UUID().uuidString.lowercased())", versionID: UUID().uuidString, cached: cached),
                       LiveWarmTarget(boardScreenID: other, versionID: nil)]
        commander.stringReplies = ["\(screen),\(other)", nil]
        _ = await frame.liveOpenFlow(roomID: room, targets: targets)
        #expect((commander.stringCalls.first?.arguments["screens"] as? [[String: Any]])?.count == 2)
        let input = try #require(commander.stringCalls.last?.arguments["input"] as? [String: Any])
        #expect(input["preRead"] as? String == batch)
        #expect((input["screens"] as? [[String: Any]])?.count == 3)
    }

    @Test func skipsReadsForCompiledVersionsAndOlderSites() async throws {
        let (frame, commander) = try setup { _ in
            Issue.record("Unexpected HTTP read")
            return (500, "")
        }
        commander.stringReplies = ["", opened, "", opened, nil, opened]
        for disk in [true, false, false] {
            let result = await frame.liveOpen(roomID: room, boardScreenID: screen, boardHTML: nil, versionID: version,
                                              urgent: true, external: true, documentless: disk)
            #expect(result == LiveOpenResult.parse(opened))
        }
        #expect(commander.stringReplies.isEmpty)
    }
}
