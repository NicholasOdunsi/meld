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

    private func load(_ html: String, store: RuntimeStore) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(RuntimeSchemeHandler(store: store), forURLScheme: RuntimeSchemeHandler.scheme)
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let waiter = PageLoadWaiter()
        web.navigationDelegate = waiter
        web.loadHTMLString(html, baseURL: nil)
        try #require(await waiter.finished(timeout: .seconds(8)))
        return web
    }

    private func flowReply() throws -> LiveFlowReply {
        let json = try String(contentsOf: tests.appending(path: "Fixtures/live-flow.json"), encoding: .utf8)
        return try #require(LiveFlowReply.parse(json))
    }

    private let source = FakeBoardSource()

    private func flowHost(cached: Int = 0, withRuntime: Bool = true) async throws -> (LiveScreenHost, String, LiveFlowReply) {
        let runtime = try prepare()
        let reply = try flowReply()
        engine.flow = reply
        let store = BoardStore(roomID: "room", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        let ids = reply.screens.map(\.boardScreenId)
        let frame = BoardFactory.screenFrame(screenID: ids[0], rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: store.ids)
        store.edit { $0.append(frame) }
        let documents = ScreenDocumentStore(directory: directory.appending(path: "pages"))
        if cached > 0 {
            for member in reply.screens.prefix(cached) {
                let html = try #require(member.document)
                let page = CachedScreenDocument(runtimeHash: member.runtimeHash, document: html, kind: member.kind,
                                                files: member.files, entry: member.entry, editable: member.editable)
                await documents.save(page, versionID: member.versionId)
            }
            if withRuntime {
                let bundle = try #require(engine.runtime)
                try #require(await runtime.ensure(bundle.hash) { bundle })
            }
        }
        let host = LiveScreenHost(store: store, engine: engine, documents: documents, runtimes: runtime)
        let keys = ["welcome", "signup", "finish"]
        let screens = zip(reply.screens, keys).map { member, key in
            StreamScreen(id: String(member.boardScreenId.dropFirst(3)), name: key, state: .built,
                         versionID: member.versionId.uuidString, formFactor: "mobile", createdAt: .distantPast, updating: false, screenKey: key)
        }
        host.screens = { screens + [StreamScreen(id: "4", name: "Other", state: .built, versionID: nil, formFactor: "mobile",
                                                createdAt: .distantPast, updating: false, screenKey: "outside")] }
        host.flows = { [StreamFlow(id: "flow", name: "Picnic", kind: .design, status: .ready, starID: nil,
                                   plan: FlowPlan(screens: keys.map {
                                       FlowPlan.Screen(key: $0, name: $0, role: .main, from: nil, purpose: nil, samplePath: nil)
                                   }, links: []))] }
        return (host, frame.id, reply)
    }

    @Test(arguments: [false, true]) func coldFlowWaitsForNavigationBeforeSwitching(earlyHop: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (host, frame, reply) = try await flowHost()
        let ids = reply.screens.map(\.boardScreenId)
        engine.held.insert("flow")
        host.togglePlay(frame)
        var single = try #require(host.session)
        await single.open()
        single.receive(.ready)
        single.markPainted()
        #expect(!single.inFlow && single.document.contains("orion-runtime://bundle/"))
        #expect(engine.openedScreens == [ids[0]])
        let flow = try #require(host.preparingFlow)
        for _ in 0..<200 where engine.flowRequests.isEmpty { await Task.yield() }
        try #require(engine.flowRequests.count == 1)
        if earlyHop {
            engine.externalReply = nil
            single.receive(.goto("signup"))
            single = try #require(host.incoming)
            await single.open()
            single.receive(.ready)
            single.markPainted()
            #expect(!single.inFlow && host.route?.current == ids[1])
            #expect(engine.openedScreens == Array(ids.prefix(2)))
        }
        let load = single.loadID
        let session = single.session
        engine.release("flow")
        await flow.open(urgent: false)
        try #require(flow.document == reply.host && flow.loadID == 1)
        #expect(host.mountedPages.first === flow && host.mountedPages.last === single)
        #expect(flow.boardScreenID == ids[0])
        flow.receive(.ready)
        flow.markPainted()
        let hostLoad = flow.loadID
        #expect(host.session === single && host.incoming == nil && single.loadID == load)
        #expect(!engine.closes.contains(session))
        single.receive(.goto("finish"))
        try #require(host.incoming === flow)
        #expect(host.session === single && host.mountedPages.contains { $0 === flow })
        #expect(flow.hostCommands.last?.action == .flowGo(ids[2]))
        flow.receive(.flowMoved(ids[2]))
        #expect(flow.loadID == hostLoad)
        #expect(host.session === flow && flow.session == reply.screens[2].session)
        #expect(host.route?.current == ids[2])
        #expect(host.route?.backStack == Array(ids.prefix(earlyHop ? 2 : 1)))
        #expect(engine.flowRequests.count == 1 && !engine.openedScreens.contains(ids[2]))
        for _ in 0..<200 where !engine.closes.contains(session) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(engine.closes.filter { $0 == session }.count == 1)
        host.sleep()
    }

    @Test func gotoBeforeHostPaintUsesSingleThenNextGotoReusesPaintedHost() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (host, frame, reply) = try await flowHost()
        let ids = reply.screens.map(\.boardScreenId)
        host.togglePlay(frame)
        let first = try #require(host.session)
        await first.open()
        first.receive(.ready)
        first.markPainted()
        let flow = try #require(host.preparingFlow)
        await flow.open(urgent: false)
        flow.receive(.ready)
        let load = flow.loadID
        try #require(load == 1 && !flow.hasPainted)
        engine.externalReply = nil
        first.receive(.goto("signup"))
        let second = try #require(host.incoming)
        try #require(second !== flow && host.preparingFlow === flow)
        await second.open()
        second.receive(.ready)
        second.markPainted()
        flow.markPainted()
        #expect(host.session === second && host.route?.current == ids[1])
        second.receive(.goto("finish"))
        #expect(host.incoming === flow && host.session === second)
        #expect(flow.hostCommands.last?.action == .flowGo(ids[2]))
        flow.receive(.flowMoved(ids[2]))
        #expect(host.session === flow && flow.loadID == load)
        #expect(host.route?.backStack == Array(ids.prefix(2)))
        #expect(engine.flowRequests.count == 1)
        host.sleep()
    }

    @Test(arguments: [false, true]) func incompleteCacheKeepsTheHostOffscreenUntilStopped(missingRuntime: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (host, frame, reply) = try await flowHost(cached: missingRuntime ? 3 : 1, withRuntime: !missingRuntime)
        if !missingRuntime { engine.externalReply = try self.reply("documentless") }
        host.togglePlay(frame)
        let single = try #require(host.session)
        await single.open()
        let flow = try #require(host.preparingFlow)
        await flow.open(urgent: false)
        #expect(engine.flowRequests.first?.map { $0.cached != nil } == [!missingRuntime, false, false])
        #expect(engine.documentlessRequests.first == !missingRuntime)
        #expect(host.session === single && !single.inFlow && flow.inFlow)
        #expect(host.mountedPages.first === flow && host.mountedPages.last === single)
        host.sleep()
        for _ in 0..<200 where !flow.isClosed { await Task.yield() }
        #expect(host.preparingFlow == nil && flow.isClosed)
        #expect(Set(reply.screens.map(\.session)).isSubset(of: engine.closes))
    }

    @Test(arguments: [false, true]) func failedFlowKeepsSinglePages(duringPaint: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (host, frame, reply) = try await flowHost()
        if !duringPaint { engine.flow = nil }
        host.togglePlay(frame)
        let single = try #require(host.session)
        await single.open()
        await host.preparingFlow?.open(urgent: false)
        if duringPaint {
            let flow = try #require(host.preparingFlow)
            flow.receive(.error("Flow screen unavailable"))
            #expect(!host.mountedPages.contains { $0 === flow })
        }
        #expect(engine.flowRequests.count == 1 && host.preparingFlow == nil)
        #expect(!single.inFlow && engine.documentlessRequests == [false])
        single.receive(.ready)
        single.markPainted()
        engine.externalReply = nil
        single.receive(.goto("signup"))
        let next = try #require(host.incoming)
        await next.open()
        next.markPainted()
        #expect(host.session === next && !next.inFlow)
        #expect(host.route?.current == reply.screens[1].boardScreenId)
        #expect(engine.flowRequests.count == 1)
        host.sleep()
    }

    @Test(arguments: [false, true]) func flowMovesEditAndStopOrLeave(outside: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (host, frame, reply) = try await flowHost(cached: 3)
        let ids = reply.screens.map(\.boardScreenId)
        host.togglePlay(frame)
        let page = try #require(host.session)
        await page.open()
        try #require(page.inFlow)
        #expect(engine.flowRequests.first?.allSatisfy { $0.cached != nil } == true)
        #expect(engine.openedScreens.isEmpty && host.preparingFlow == nil)
        page.receive(.ready)
        page.markPainted()
        let load = page.loadID
        page.receive(.flowMoved(ids[1]))
        host.use(frame, on: ids[2])
        #expect(page.hostCommands.last?.action == .flowGo(ids[2]))
        page.receive(.flowMoved(ids[2]))
        #expect(host.route?.backStack == [ids[0], ids[1]])
        host.back(frame)
        #expect(page.hostCommands.last?.action == .flowBack(ids[1]))
        #expect(host.route?.current == ids[2])
        page.receive(.flowMoved(ids[1]))
        #expect(host.route?.backStack == [ids[0]])
        #expect(host.route?.current == ids[1])
        #expect(host.mountedPages.count == 1 && host.session === page)
        #expect(page.session == reply.screens[1].session && page.files == reply.screens[1].files)
        #expect(host.playState(of: frame) == .stop && host.canGoBack(frame))
        host.edit(frame)
        page.receive(.picked(src: "App.tsx:4:9", label: "Next", epoch: 1))
        await page.settled()
        await page.tweak(field: "text", value: "Done", index: nil)
        #expect(engine.editedSessions == [page.session, page.session])
        #expect(page.hostCommands.last?.action == .flowUpdate(ids[1], "<html>Hello</html>"))
        #expect(page.loadID == load && page.document == reply.host)
        host.use(frame)
        #expect(engine.flowRequests.count == 1 && engine.openedScreens.isEmpty)
        if outside {
            page.receive(.goto("outside"))
            let incoming = try #require(host.incoming)
            await incoming.open()
            incoming.markPainted()
            #expect(host.route?.current == "ds-4" && host.session === incoming)
            #expect(engine.openedScreens == ["ds-4"])
        } else {
            host.togglePlay(frame)
            #expect(host.session !== page && host.route == nil)
            #expect(host.playState(of: frame) == .play)
            for _ in 0..<100 where engine.closes.count < 3 { await Task.yield() }
            #expect(Set(engine.closes) == Set(reply.screens.map(\.session)))
            host.togglePlay(frame)
            await host.session?.open()
            #expect(engine.flowRequests.last?.allSatisfy { $0.cached != nil } == true)
        }
        host.sleep()
    }

    @Test func webKitKeepsTheNameAcrossTwoMovesAndTwoBacks() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try prepare()
        let runtime = try #require(engine.runtime)
        try #require(await store.ensure(runtime.hash) { runtime })
        let flow = try flowReply()
        let web = try await load(flow.host, store: store)
        let result = try await web.callAsyncJavaScript("""
        const frames = Array.from(document.querySelectorAll('iframe'));
        const doc = i => frames[i].contentDocument;
        for (let i = 0; i < 100 && !doc(2).querySelector('h1'); i++) {
          await new Promise(resolve => setTimeout(resolve, 20));
        }
        const messages = [];
        window.addEventListener('message', event => {
          if (event.source === window && event.data.type === 'flow-moved') messages.push(event.data);
        });
        const move = async (action, target) => {
          const count = messages.length;
          action();
          for (let i = 0; i < 100 && messages.length === count; i++) {
            await new Promise(resolve => setTimeout(resolve, 10));
          }
          if (frames[target].hidden) throw new Error('Expected frame ' + target);
        };
        doc(0).querySelector('input').value = 'Sunday picnic';
        await move(() => doc(0).querySelector('button').click(), 1);
        await move(() => doc(1).querySelector('button').click(), 2);
        const back = () => window.postMessage({source:'orion-host', type:'flow-back'}, '*');
        await move(back, 1);
        await move(back, 0);
        return {name:doc(0).querySelector('input').value, messages};
        """, contentWorld: .page) as? [String: Any]
        #expect(result?["name"] as? String == "Sunday picnic")
        let messages = try #require(result?["messages"] as? [[String: String]])
        #expect(messages.compactMap { LiveFrameMessage(body: $0) } == [1, 2, 1, 0].map { .flowMoved(flow.screens[$0].boardScreenId) })
    }

    @Test(arguments: [false, true]) func webKitRunsTheCapturedScreenAndRejectsAnUnknownHash(inFrame: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try prepare()
        let runtime = try #require(engine.runtime)
        try #require(await store.ensure(runtime.hash) { runtime })
        guard case .ok(_, let html?, _, _, _, _, _, _) = engine.externalReply else {
            Issue.record("Missing external document")
            return
        }
        let escaped = html.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
        let web = try await load(inFrame ? "<iframe srcdoc=\"\(escaped)\"></iframe>" : html, store: store)
        let title = try await web.callAsyncJavaScript("""
        const doc = document.querySelector('iframe')?.contentDocument ?? document;
        for (let i = 0; i < 50 && !doc.querySelector('h1'); i++) {
          await new Promise(resolve => setTimeout(resolve, 20));
        }
        return doc.querySelector('h1')?.textContent ?? doc.body.innerText;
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
