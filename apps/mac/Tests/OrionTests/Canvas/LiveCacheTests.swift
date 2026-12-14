@testable import OrionAppCore
import Testing
import WebKit
@testable import Orion

@MainActor
struct LiveCacheTests {
    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let engine = FakeLiveEngine()
    private let version = "22222222-2222-4222-8222-222222222222"
    private let tests = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func page(_ runtimes: RuntimeStore) -> LiveScreenSession {
        LiveScreenSession(elementID: "card", roomID: "room", boardScreenID: "screen", boardHTML: nil,
                          versionID: version, engine: engine, documents: ScreenDocumentStore(directory: directory), runtimes: runtimes)
    }

    // Captured from createLiveEngine with the real compiler and the vendored runtime.
    private func reply(_ name: String) throws -> LiveOpenResult {
        let json = try String(contentsOf: tests.appending(path: "Fixtures/live-\(name).json"), encoding: .utf8)
        return LiveOpenResult.parse(json)
    }

    private func bundle(_ js: String) throws -> LiveRuntime {
        let hash = RuntimeStore.digest(Data(js.utf8))
        let data = try JSONEncoder().encode(["status": "ok", "hash": hash, "js": js])
        return try #require(LiveRuntime.parse(String(decoding: data, as: UTF8.self)))
    }

    private func prepare() throws -> RuntimeStore {
        let url = tests.deletingLastPathComponent().deletingLastPathComponent().appending(path: "web/public/screen-runtime/runtime.js")
        engine.runtime = try bundle(String(contentsOf: url, encoding: .utf8))
        engine.externalReply = try reply("open")
        return RuntimeStore(directory: directory)
    }

    @Test func screensSurviveRestartAndReadsUpdateEvictionOrder() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let page = CachedScreenDocument(runtimeHash: "bundle", document: "<main>Hi</main>", kind: "html",
                                        files: ["index.html": "Hi"], entry: "index.html", editable: true)
        let size = try JSONEncoder().encode(page).count
        let store = ScreenDocumentStore(directory: directory, limit: size * 2)
        let a = UUID(), b = UUID(), c = UUID()
        await store.save(page, versionID: a)
        await store.save(page, versionID: b)
        #expect(await store.read(versionID: a) == page)
        await store.save(page, versionID: c)
        let reopened = ScreenDocumentStore(directory: directory)
        #expect(await reopened.read(versionID: a) == page)
        #expect(await reopened.read(versionID: b) == nil)
        #expect(await reopened.read(versionID: c) == page)
    }

    @Test func runtimeKeepsTwoAndVerifiesTheBytes() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = RuntimeStore(directory: directory)
        let bundles = try (1...3).map { try bundle("window.version = \($0);") }
        #expect(await store.ensure(bundles[0].hash) { bundles[1] } == false)
        for item in bundles {
            #expect(await store.ensure(item.hash) { item })
            #expect(await store.data(for: item.hash) == Data(item.js.utf8))
        }
        #expect(await store.contains(bundles[0].hash) == false)
        #expect(await store.contains(bundles[1].hash))
        #expect(await store.contains(bundles[2].hash))
    }

    @Test func cachedPageShowsBeforeTheSessionArrivesAndDoesNotReload() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let cold = page(try prepare())
        await cold.open()
        #expect(cold.document.contains("orion-runtime://bundle/"))
        #expect(cold.kind == "react" && cold.entry == "App.tsx" && cold.editable)
        #expect(cold.files["App.tsx"]?.contains("Welcome") == true)
        let html = cold.document
        await cold.close()
        engine.externalReply = try reply("documentless")
        engine.held.insert("screen")
        let warm = page(RuntimeStore(directory: directory))
        await warm.open()
        #expect(warm.session.isEmpty && warm.document == html)
        #expect(warm.files == cold.files && warm.editable)
        let load = warm.loadID
        for _ in 0..<200 where engine.openedScreens.count < 2 { await Task.yield() }
        #expect(engine.documentlessRequests == [false, true])
        warm.receive(.picked(src: "App.tsx:0:2", label: "Heading", epoch: 1))
        engine.release("screen")
        await warm.settled()
        #expect(warm.session == "0e9b6f63-12a4-452b-9677-7128b5ed9a0a")
        #expect(warm.loadID == load && warm.document == html)
        #expect(engine.runtimeRequests == 1)
        #expect(engine.inspectedSources.count == 1)
        await warm.close()
    }

    @Test func webKitRunsTheCapturedScreenAndRejectsAnUnknownHash() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try prepare()
        let runtime = try #require(engine.runtime)
        try #require(await store.ensure(runtime.hash) { runtime })
        guard case .ok(_, let html?, _, _, _, _, _, _) = engine.externalReply else {
            Issue.record("Missing external document")
            return
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(RuntimeSchemeHandler(store: store), forURLScheme: RuntimeSchemeHandler.scheme)
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let waiter = PageLoadWaiter()
        web.navigationDelegate = waiter
        web.loadHTMLString(html, baseURL: nil)
        try #require(await waiter.finished(timeout: .seconds(8)))
        let title = try await web.callAsyncJavaScript("""
        for (let i = 0; i < 50 && !document.querySelector('h1'); i++) {
          await new Promise(resolve => setTimeout(resolve, 20));
        }
        return document.querySelector('h1')?.textContent ?? document.body.innerText;
        """, contentWorld: .page) as? String
        #expect(title == "Welcome")
        let failed = try await web.callAsyncJavaScript("""
        const script = document.createElement('script');
        script.src = 'orion-runtime://bundle/' + '0'.repeat(64) + '.js';
        return await new Promise(resolve => {
          setTimeout(() => resolve(false), 3000);
          script.onerror = () => resolve(true);
          script.onload = () => resolve(false);
          document.head.append(script);
        });
        """, contentWorld: .page)
        #expect(failed as? Bool == true)
    }

    @Test func missingBundleFallsBackAndClosesTheExternalSession() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        engine.externalReply = try reply("open")
        let screen = page(RuntimeStore(directory: directory))
        await screen.open()
        #expect(engine.externalRequests == [true, false])
        #expect(engine.closes.count == 1)
        #expect(screen.document == "<html>Hi</html>")
        await screen.close()
    }

    @Test func errorsAfterReadyDoNotRejectTheRuntime() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try prepare()
        let screen = page(store)
        await screen.open()
        screen.receive(.ready)
        screen.markPainted()
        screen.receive(.error("Screen failed"))
        #expect(screen.isFailed)
        #expect(engine.externalRequests == [true])
        let hash = try #require(engine.runtime?.hash)
        #expect(await store.contains(hash))
        await screen.close()
    }

    @Test(arguments: [true, false]) func errorBeforeReadyOrPaintTimeoutRetriesOnce(scriptError: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try prepare()
        let screen = page(store)
        await screen.open()
        if scriptError {
            screen.receive(.error("Script failed"))
        } else {
            screen.receive(.ready)
        }
        for _ in 0..<250 where engine.externalRequests.count < 2 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(screen.document == "<html>Hi</html>")
        #expect(engine.externalRequests == [true, false])
        #expect(engine.closes.count == 1)
        let hash = try #require(engine.runtime?.hash)
        // Only a runtime that failed to load is set aside; a slow paint keeps it.
        #expect(await store.contains(hash) == !scriptError)
        screen.receive(.error("Another error"))
        #expect(screen.isFailed)
        await screen.close()
    }
}
