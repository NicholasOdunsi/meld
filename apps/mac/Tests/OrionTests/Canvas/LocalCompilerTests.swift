import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct LocalCompilerTests {
    private let room = "e4000000-0000-4000-8000-000000000001"
    private let first = "e5000000-0000-4000-8000-000000000001"
    private let next = "e5000000-0000-4000-8000-000000000002"
    private let version = "e6000000-0000-4000-8000-000000000001"
    private let newer = "e6000000-0000-4000-8000-000000000002"
    private var screen: String { "ds-\(first)" }
    private var record: String {
        #"{"status":"ok","versionId":"\#(version)","screenId":"\#(first)","legacy":false,"source":{"kind":"react","files":{"App.tsx":"export default () => <main>Welcome</main>"},"entry":"App.tsx"}}"#
    }
    private var second: String {
        #"{"status":"ok","versionId":"\#(newer)","screenId":"\#(next)","legacy":true,"name":"Details","formFactor":"mobile","layout":null,"preview":{"markup":"<main>Details</main>","styles":"main{}","script":null,"actions":[]}}"#
    }

    private func setup(supported: Bool = true, send: @escaping (URLRequest) throws -> String) async throws -> FrameModel {
        let frame = FrameModel()
        let base = try #require(URL(string: "https://orion.test"))
        frame.liveHTTP = CanvasHTTP(baseURL: base, cookies: { [] }) { request in
            let url = try #require(request.url)
            let head = request.httpMethod == "HEAD"
            if head {
                #expect(url.path == "/api/rooms/\(room)/screens/\(first)/version")
                #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            }
            let response = try #require(HTTPURLResponse(
                url: url, statusCode: head ? 204 : 200, httpVersion: nil,
                headerFields: head && supported ? ["X-Orion-Screen-Version": "1"] : [:]))
            return (head ? Data() : Data(try send(request).utf8), response)
        }
        frame.update(FrameSnapshot(workspaceID: "ws", path: "/ws/rooms/\(room)", projects: [
            FrameProject(id: "p1", name: "Orion", icon: "rocket", color: "teal"),
        ], tabs: [FrameTab(id: room, projectID: "p1", name: "Main", createdAt: "1")], hasTasteUpdates: false))
        let screens = [first, next].map { id in
            ["id": id, "name": "Screen", "state": "built", "createdAt": "2026-12-12T00:00:00Z",
             "screenKey": id == first ? "welcome" : "details"]
        }
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": room, "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true], "screens": screens,
        ])))
        await frame.localCompiler.probe?.value
        return frame
    }

    // No frame commander. These opens, edits and saves have only the bundled WebKit compiler.
    @Test func playsFlowAndSavesWithoutTheSite() async throws {
        var requests: [String] = []
        let frame = try await setup { request in
            requests.append(request.httpMethod ?? "")
            if request.httpMethod == "PUT" {
                #expect(request.url?.path == "/api/rooms/\(room)/screens/\(first)/version")
                let body = try #require(request.httpBody)
                let fields = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
                #expect(fields["baseVersionId"] as? String == version)
                #expect(fields["screenId"] == nil)
                #expect((fields["files"] as? [String: String])?["App.tsx"]?.contains("Updated") == true)
                return #"{"status":"saved","versionId":"\#(newer)"}"#
            }
            if request.url?.path.hasSuffix("/live-flow") == true {
                #expect(request.url?.query == "screens=ds-\(next)")
                return #"{"records":[\#(second)]}"#
            }
            #expect(request.url?.path.hasSuffix("/live-screen/\(screen)") == true)
            return record
        }
        let opened = await frame.liveOpen(roomID: room, boardScreenID: screen, boardHTML: nil, versionID: version,
                                          urgent: true, external: true, documentless: false)
        guard case .ok(let session, let document, _, _, _, _, _, let hash) = opened else {
            Issue.record("The bundled React compiler did not open the screen")
            return
        }
        let runtime = try #require(hash)
        #expect(await RuntimeStore.shared.data(for: runtime) != nil)
        #expect(document?.contains("orion-runtime://bundle/\(runtime).js") == true)
        #expect(await frame.liveClose(session: session) == .unchanged)
        let flow = try #require(await frame.liveOpenFlow(roomID: room, targets: [
            LiveWarmTarget(boardScreenID: screen, versionID: version),
            LiveWarmTarget(boardScreenID: "ds-\(next)", versionID: newer),
        ]))
        #expect(flow.host.contains("Welcome"))
        #expect(flow.host.contains("Details"))
        let legacy = try #require(flow.screens.last?.document)
        #expect(legacy.contains("--spacing-3: "))
        #expect(!legacy.contains("--spacing-3: ;"))
        #expect(!legacy.contains("--color-text-primary: ;"))
        let editing = try #require(flow.screens.first?.session)
        let change = await frame.liveSetCode(session: editing, files: ["App.tsx": "export default () => <main>Updated</main>"])
        guard case .ok = change else { Issue.record("Local editing failed"); return }
        #expect(await frame.liveClose(session: editing) == .saved(versionID: newer))
        #expect(frame.localCompiler.owner(of: editing) == nil)
        #expect(requests == ["GET", "GET", "PUT"])
    }

    @Test(arguments: [true, false])
    func fallsBackToStreamPageWhenUnsupportedOrReadFails(supported: Bool) async throws {
        var reads = 0
        let frame = try await setup(supported: supported) { _ in
            reads += 1
            throw URLError(.cannotConnectToHost)
        }
        let commander = FakeFrameCommander()
        frame.commander = commander
        let reply = #"{"status":"ok","session":"page","document":"<main>Hi</main>","kind":"html","files":{"index.html":"Hi"},"entry":"index.html","editable":true}"#
        commander.stringReplies = [nil, reply]
        #expect(await frame.liveOpen(roomID: room, boardScreenID: screen, boardHTML: nil) == LiveOpenResult.parse(reply))
        #expect(reads == (supported ? 1 : 0))
        #expect(frame.localCompiler.owner(of: "page") == nil)
    }
}
