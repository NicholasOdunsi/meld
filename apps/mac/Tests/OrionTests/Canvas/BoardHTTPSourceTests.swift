import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct BoardHTTPSourceTests {
    private let room = "6f9619ff-8b86-4011-b42d-00c04fc964ff"
    private let base = URL(string: "https://orion.test:8443/dev/demo-sign-in")

    // Captured from the board route test's save, stale save and reopen.
    private let saved = #"{"status":"saved","revision":1}"#
    private let conflict = #"{"status":"conflict","revision":1}"#
    private let board = #"{"status":"ok","revision":1,"elements":[{"id":"box","type":"rectangle","x":24,"y":12,"width":160,"height":90}],"screens":[{"id":"welcome","rev":2,"html":"<h1>Welcome</h1>","snapshot":true}]}"#
    private let error = #"{"status":"error"}"#

    private func response(_ request: URLRequest, _ status: Int, _ json: String) throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        let http = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        return (Data(json.utf8), http)
    }

    @Test func readsAndSavesWithCurrentSiteCookies() async throws {
        let page = FakeBoardSource()
        page.readResult = .failed
        var generation = 0
        let http = CanvasHTTP(baseURL: try #require(base), cookies: {
            generation += 1
            return ["orion.test", "other.test", "anotherorion.test"].compactMap { domain in
                HTTPCookie(properties: [.domain: domain, .path: "/", .name: "session", .value: "test-\(generation)"])
            }
        }, send: { request in
            #expect(request.url?.absoluteString == "https://orion.test:8443/api/rooms/\(room)/board")
            #expect(!request.httpShouldHandleCookies)
            #expect(request.value(forHTTPHeaderField: "Cookie") == "session=test-\(generation)")
            if generation == 1 {
                #expect(request.httpMethod == "GET")
                #expect(request.httpBody == nil)
                return try response(request, 200, board)
            }
            #expect(request.httpMethod == "PUT")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let body = try #require(request.httpBody)
            let fields = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            #expect(fields["expectedRevision"] as? Int == 0)
            let raw = try #require(fields["document"] as? String)
            let document = try BoardDocument.decode(Data(raw.utf8))
            #expect(BoardReadResult.ok(revision: 1, document: document) == BoardReadResult.parse(board))
            return try response(request, 200, generation == 2 ? saved : conflict)
        })
        let source = BoardHTTPSource(http: http, page: page)
        let result = await source.readBoard(roomID: room)
        guard case .ok(let revision, let document) = result else {
            Issue.record("Board read failed")
            return
        }
        #expect(revision == 1)
        #expect(document.element(id: "box")?.width == 160)
        #expect(document.screens == [BoardScreen(id: "welcome", rev: 2, html: "<h1>Welcome</h1>", snapshot: true)])
        let data = try document.encoded()
        #expect(await source.saveBoard(roomID: room, expectedRevision: 0, document: data) == .saved(revision: 1))
        #expect(await source.saveBoard(roomID: room, expectedRevision: 0, document: data) == .conflict(revision: 1))
        #expect(page.saves.isEmpty)
    }

    @Test(arguments: [404, nil] as [Int?])
    func fallsBackForMissingRouteOrNetworkError(status: Int?) async throws {
        let page = FakeBoardSource()
        let http = CanvasHTTP(baseURL: try #require(base), cookies: { [] }) { request in
            guard let status else { throw URLError(.notConnectedToInternet) }
            return try response(request, status, "<html>Not found</html>")
        }
        let source = BoardHTTPSource(http: http, page: page)
        #expect(await source.readBoard(roomID: room) == page.readResult)
        let document = BoardDocument(screens: [BoardScreen(id: "welcome", rev: 1, html: "<p>Hello</p>")])
        let data = try document.encoded()
        #expect(await source.saveBoard(roomID: room, expectedRevision: 7, document: data) == .saved(revision: 8))
        #expect(page.saves.first?.revision == 7)
        #expect(page.saves.first?.document == document)
    }

    @Test(arguments: [401, 500, 200])
    func doesNotRetryErrorsThroughThePage(status: Int) async throws {
        let page = FakeBoardSource()
        let http = CanvasHTTP(baseURL: try #require(base), cookies: { [] }) { request in
            try response(request, status, error)
        }
        let source = BoardHTTPSource(http: http, page: page)
        #expect(await source.readBoard(roomID: room) == .failed)
        let data = try BoardDocument().encoded()
        #expect(await source.saveBoard(roomID: room, expectedRevision: 0, document: data) == .failed)
        #expect(page.saves.isEmpty)
    }

    @Test func sendsRemovedScreensAndFlowsToTheItemsRoute() async throws {
        let page = FakeBoardSource()
        var statuses = [200, 500, 404]
        let http = CanvasHTTP(baseURL: try #require(base), cookies: { [] }, send: { request in
            #expect(request.url?.absoluteString == "https://orion.test:8443/api/rooms/\(room)/board/items")
            #expect(request.httpMethod == "PUT")
            let body = try #require(request.httpBody)
            let fields = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            #expect(fields["screenIds"] as? [String] == ["s1"])
            #expect(fields["flowIds"] as? [String] == [])
            #expect(fields["deleted"] as? Bool == true)
            let status = statuses.removeFirst()
            return try response(request, status, status == 200 ? #"{"status":"ok"}"# : error)
        })
        let source = BoardHTTPSource(http: http, page: page)
        #expect(await source.setItemsDeleted(roomID: room, screenIDs: ["s1"], flowIDs: [], deleted: true))
        #expect(await !source.setItemsDeleted(roomID: room, screenIDs: ["s1"], flowIDs: [], deleted: true))
        // An older site without the route: not done, so the store tries again later.
        #expect(await !source.setItemsDeleted(roomID: room, screenIDs: ["s1"], flowIDs: [], deleted: true))
    }
}
