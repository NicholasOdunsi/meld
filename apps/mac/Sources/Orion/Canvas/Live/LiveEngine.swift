import Foundation
import OrionAppCore

/// One screen to read and compile ahead of the tap. `versionID` is omitted when it isn't a uuid.
struct LiveWarmTarget: Equatable, Sendable {
    var boardScreenID: String
    var versionID: String?
    var cached: CachedScreenDocument?

    var arguments: [String: any Sendable] {
        var row: [String: any Sendable] = ["boardScreenId": boardScreenID]
        if let versionID, UUID(uuidString: versionID) != nil {
            row["versionId"] = versionID.lowercased()
            if let cached {
                let source: [String: any Sendable] = ["kind": cached.kind, "files": cached.files, "entry": cached.entry]
                row["cached"] = ["runtimeHash": cached.runtimeHash, "document": cached.document, "source": source] as [String: any Sendable]
            }
        }
        return row
    }
}

struct LiveFlowReply: Decodable {
    struct Member: Decodable {
        let boardScreenId: String
        let session: String
        let versionId: UUID
        let runtimeHash: String
        let document: String?
        let kind: String
        var files: [String: String]
        let entry: String
        let editable: Bool
    }

    let host: String
    let screens: [Member]
    private let status: String

    static func parse(_ json: String) -> Self? {
        guard let reply = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)),
              reply.status == "ok", !reply.host.isEmpty, (1...12).contains(reply.screens.count),
              Set(reply.screens.map(\.boardScreenId)).count == reply.screens.count,
              Set(reply.screens.map(\.session)).count == reply.screens.count,
              Set(reply.screens.map(\.runtimeHash)).count == 1,
              reply.screens.allSatisfy({ !$0.session.isEmpty && ($0.kind == "html" || $0.kind == "react") }) else { return nil }
        return reply
    }
}

/// The page's live engine, called the same way `readBoard` is: one string of JSON back.
@MainActor
protocol LiveEngine: AnyObject {
    func liveOpen(roomID: String, boardScreenID: String, boardHTML: String?) async -> LiveOpenResult
    /// `urgent` is a tap. A warm-up passes false, so a later tap can jump ahead of it.
    func liveOpen(roomID: String, boardScreenID: String, boardHTML: String?, versionID: String?, urgent: Bool,
                  external: Bool, documentless: Bool) async -> LiveOpenResult
    func liveRuntime() async -> LiveRuntime?
    func liveOpenFlow(roomID: String, targets: [LiveWarmTarget]) async -> LiveFlowReply?
    /// Pulls a screen that is still queued behind warm-ups out to the front.
    func liveBoost(boardScreenID: String) async
    /// Reads and compiles these screens in the background. Does not open a page.
    func liveWarm(roomID: String, targets: [LiveWarmTarget]) async
    func liveInspect(session: String, src: String) async -> LiveInspectResult
    func liveTweak(session: String, src: String, field: String, value: String, index: Int?) async -> LiveTweakResult
    /// `src` is the element that's selected, so history can hand back its new byte range.
    func liveHistory(session: String, undo: Bool, src: String?) async -> LiveTweakResult
    func liveSetCode(session: String, files: [String: String]) async -> LiveCodeResult
    func liveClose(session: String) async -> LiveCloseResult
    func livePaste(roomID: String, name: String, code: String, formFactor: String) async -> LivePasteResult
}

extension LiveEngine {
    func liveHistory(session: String, undo: Bool) async -> LiveTweakResult {
        await liveHistory(session: session, undo: undo, src: nil)
    }

    func liveOpen(roomID: String, boardScreenID: String, boardHTML: String?, versionID: String?, urgent: Bool,
                  external: Bool, documentless: Bool) async -> LiveOpenResult {
        await liveOpen(roomID: roomID, boardScreenID: boardScreenID, boardHTML: boardHTML)
    }

    func liveRuntime() async -> LiveRuntime? { nil }
    func liveOpenFlow(roomID: String, targets: [LiveWarmTarget]) async -> LiveFlowReply? { nil }

    func liveBoost(boardScreenID: String) async {}

    func liveWarm(roomID: String, targets: [LiveWarmTarget]) async {}
}

private enum LiveEngineCopy {
    static let loadFailed = "This screen could not be loaded."
    static let failed = "Something went wrong. Try again."
}

extension FrameModel: LiveEngine {
    func liveOpen(roomID: String, boardScreenID: String, boardHTML: String?) async -> LiveOpenResult {
        await liveOpen(roomID: roomID, boardScreenID: boardScreenID, boardHTML: boardHTML, versionID: nil, urgent: true,
                       external: false, documentless: false)
    }

    func liveOpen(roomID: String, boardScreenID: String, boardHTML: String?, versionID: String?, urgent: Bool,
                  external: Bool, documentless: Bool) async -> LiveOpenResult {
        guard visibleStream?.roomID == roomID else { return .error(LiveEngineCopy.loadFailed) }
        var arguments: [String: any Sendable] = [
            "roomId": roomID, "boardScreenId": boardScreenID, "priority": urgent ? "now" : "warm",
        ]
        if let boardHTML { arguments["boardHtml"] = boardHTML }
        if let versionID, UUID(uuidString: versionID) != nil { arguments["versionId"] = versionID.lowercased() }
        if external { arguments["runtime"] = "external" }
        if documentless { arguments["documentless"] = true }
        if let page = localCompiler.page(for: self, roomID: roomID) {
            if let reply = await page.call("return await window.__orionStream.live.open(input)", arguments: ["input": arguments]),
               case let result = LiveOpenResult.parse(reply), case .ok(let session, _, _, _, _, _, _, _) = result {
                localCompiler.remember(session, on: page)
                guard visibleStream?.roomID == roomID, !Task.isCancelled else {
                    _ = await liveClose(session: session)
                    return .error(LiveEngineCopy.loadFailed)
                }
                return result
            }
            guard visibleStream?.roomID == roomID, !Task.isCancelled else { return .error(LiveEngineCopy.loadFailed) }
        }
        // A documentless attachment still needs source if the page has reloaded.
        let target = LiveWarmTarget(boardScreenID: boardScreenID, versionID: versionID)
        arguments["preRead"] = await liveRead(roomID: roomID, targets: [target], flow: false)
        guard visibleStream?.roomID == roomID, !Task.isCancelled else { return .error(LiveEngineCopy.loadFailed) }
        func attempt() async -> LiveOpenResult {
            let reply = await liveReply(
                """
                const live = window.__orionStream?.live;
                if (!live || (input.runtime && typeof live.runtime !== "function")) return null;
                if (!live.needsRead) delete input.preRead;
                return await live.open(input);
                """, arguments: ["input": arguments])
            return reply.map(LiveOpenResult.parse) ?? .error(LiveEngineCopy.loadFailed)
        }

        var result = await attempt()
        // Older pages strictly reject fields they don't know.
        if external, case .error = result, visibleStream?.roomID == roomID {
            arguments.removeValue(forKey: "preRead")
            arguments.removeValue(forKey: "runtime")
            arguments.removeValue(forKey: "documentless")
            result = await attempt()
        }
        if case .error = result, visibleStream?.roomID == roomID {
            arguments.removeValue(forKey: "preRead")
            arguments.removeValue(forKey: "versionId")
            arguments.removeValue(forKey: "priority")
            result = await attempt()
        }
        return result
    }

    func liveOpenFlow(roomID: String, targets: [LiveWarmTarget]) async -> LiveFlowReply? {
        guard visibleStream?.roomID == roomID else { return nil }
        var input: [String: any Sendable] = ["roomId": roomID, "screens": targets.map(\.arguments), "runtime": "external"]
        if let page = localCompiler.page(for: self, roomID: roomID) {
            var keys: [String: String] = [:]
            for screen in visibleStream?.screens ?? [] { keys[screen.id.lowercased()] = screen.screenKey }
            let local = await page.call(
                "window.setScreenKeys(keys); return await window.__orionStream.live.openFlow(input)",
                arguments: ["input": input, "keys": keys])
            if let flow = local.flatMap(LiveFlowReply.parse) {
                for member in flow.screens { localCompiler.remember(member.session, on: page) }
                guard visibleStream?.roomID == roomID, !Task.isCancelled else {
                    for member in flow.screens { _ = await liveClose(session: member.session) }
                    return nil
                }
                return flow
            }
            guard visibleStream?.roomID == roomID, !Task.isCancelled else { return nil }
        }
        input["preRead"] = await liveRead(roomID: roomID, targets: targets, flow: true)
        guard visibleStream?.roomID == roomID, !Task.isCancelled else { return nil }
        let reply = await liveReply(
            """
            const live = window.__orionStream?.live;
            if (!live?.needsRead) delete input.preRead;
            return await live?.openFlow?.(input) ?? null;
            """, arguments: ["input": input])
        return reply.flatMap(LiveFlowReply.parse)
    }

    private func liveRead(roomID: String, targets: [LiveWarmTarget], flow: Bool) async -> String? {
        let candidates = targets.filter { $0.cached == nil }
        guard !candidates.isEmpty, UUID(uuidString: roomID) != nil else { return nil }
        // The page may already have compiled or queued a version during warm-up.
        let missing = await liveReply(
            """
            const live = window.__orionStream?.live;
            if (!live?.needsRead) return null;
            return screens.filter(s => live.needsRead(s.boardScreenId, s.versionId)).map(s => s.boardScreenId).join(",");
            """, arguments: ["screens": candidates.map(\.arguments)])
        guard let missing, !missing.isEmpty, visibleStream?.roomID == roomID, !Task.isCancelled else { return nil }
        let wanted = Set(missing.components(separatedBy: ","))
        let ids = candidates.map(\.boardScreenID).filter(wanted.contains)
        return await liveHTTP.readLive(roomID: roomID, ids: ids, flow: flow)
    }

    func liveRuntime() async -> LiveRuntime? {
        let reply = await liveReply("return await window.__orionStream?.live?.runtime?.() ?? null;", arguments: [:])
        return reply.flatMap(LiveRuntime.parse)
    }

    func liveBoost(boardScreenID: String) async {
        let operation = "return await window.__orionStream?.live?.boost?.({boardScreenId}) ?? null;"
        if let roomID = visibleStream?.roomID, let page = localCompiler.page(for: self, roomID: roomID) {
            _ = await page.call(operation, arguments: ["boardScreenId": boardScreenID])
        } else {
            _ = await liveReply(operation, arguments: ["boardScreenId": boardScreenID])
        }
    }

    func liveWarm(roomID: String, targets: [LiveWarmTarget]) async {
        guard visibleStream?.roomID == roomID, !targets.isEmpty else { return }
        let operation = "return await window.__orionStream?.live?.warm?.({roomId, screens}) ?? null;"
        let arguments: [String: any Sendable] = ["roomId": roomID, "screens": targets.map(\.arguments)]
        if let page = localCompiler.page(for: self, roomID: roomID) {
            _ = await page.call(operation, arguments: arguments)
        } else {
            _ = await liveReply(operation, arguments: arguments)
        }
    }

    func liveInspect(session: String, src: String) async -> LiveInspectResult {
        let reply = await liveReply(
            "return await window.__orionStream?.live?.inspect({session, src}) ?? null;",
            arguments: ["session": session, "src": src])
        return reply.map(LiveInspectResult.parse) ?? .error(LiveEngineCopy.failed)
    }

    func liveTweak(session: String, src: String, field: String, value: String, index: Int?) async -> LiveTweakResult {
        var arguments: [String: any Sendable] = ["session": session, "src": src, "field": field, "value": value]
        if let index { arguments["index"] = index }
        let reply = await liveReply(
            "return await window.__orionStream?.live?.tweak({session, src, tweak: {field, value, ...(typeof index === \"number\" ? {index} : {})}}) ?? null;",
            arguments: arguments)
        return reply.map(LiveTweakResult.parse) ?? .error(LiveEngineCopy.failed)
    }

    func liveHistory(session: String, undo: Bool, src: String?) async -> LiveTweakResult {
        var arguments: [String: any Sendable] = ["session": session, "direction": undo ? "undo" : "redo"]
        if let src { arguments["src"] = src }
        let reply = await liveReply(
            "return await window.__orionStream?.live?.history({session, direction, ...(typeof src === \"string\" ? {src} : {})}) ?? null;",
            arguments: arguments)
        return reply.map(LiveTweakResult.parse) ?? .error(LiveEngineCopy.failed)
    }

    func liveSetCode(session: String, files: [String: String]) async -> LiveCodeResult {
        let reply = await liveReply(
            "return await window.__orionStream?.live?.setCode({session, files}) ?? null;",
            arguments: ["session": session, "files": files])
        return reply.map(LiveCodeResult.parse) ?? .error(LiveEngineCopy.failed)
    }

    func liveClose(session: String) async -> LiveCloseResult {
        let reply = await liveReply(
            "return await window.__orionStream?.live?.close({session}) ?? null;",
            arguments: ["session": session])
        localCompiler.forget(session)
        return reply.map(LiveCloseResult.parse) ?? .error(LiveEngineCopy.failed)
    }

    func livePaste(roomID: String, name: String, code: String, formFactor: String) async -> LivePasteResult {
        guard visibleStream?.roomID == roomID else { return .error(LiveEngineCopy.failed) }
        let reply = await liveReply(
            "return await window.__orionStream?.live?.paste({roomId, name, code, formFactor}) ?? null;",
            arguments: ["roomId": roomID, "name": name, "code": code, "formFactor": formFactor])
        return reply.map(LivePasteResult.parse) ?? .error(LiveEngineCopy.failed)
    }

    private func liveReply(_ body: String, arguments: [String: any Sendable]) async -> String? {
        if let session = arguments["session"] as? String, let page = localCompiler.owner(of: session) {
            return await page.call(body, arguments: arguments)
        }
        guard let commander else { return nil }
        return await commander.callString(body, arguments: arguments)
    }
}
