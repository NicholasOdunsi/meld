import Foundation
import OrionAppCore

/// One screen to read and compile ahead of the tap. `versionID` is omitted when it isn't a uuid.
struct LiveWarmTarget: Equatable, Sendable {
    var boardScreenID: String
    var versionID: String?
}

/// The page's live engine, called the same way `readBoard` is: one string of JSON back.
@MainActor
protocol LiveEngine: AnyObject {
    func liveOpen(roomID: String, boardScreenID: String, boardHTML: String?) async -> LiveOpenResult
    /// `urgent` is a tap. A warm-up passes false, so a later tap can jump ahead of it.
    func liveOpen(roomID: String, boardScreenID: String, boardHTML: String?, versionID: String?, urgent: Bool,
                  external: Bool, documentless: Bool) async -> LiveOpenResult
    func liveRuntime() async -> LiveRuntime?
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
        func attempt() async -> LiveOpenResult {
            let reply = await liveReply(
                """
                const live = window.__orionStream?.live;
                if (!live || (input.runtime && typeof live.runtime !== "function")) return null;
                return await live.open(input);
                """, arguments: ["input": arguments])
            return reply.map(LiveOpenResult.parse) ?? .error(LiveEngineCopy.loadFailed)
        }

        var result = await attempt()
        // Older pages strictly reject fields they don't know.
        if external, case .error = result, visibleStream?.roomID == roomID {
            arguments.removeValue(forKey: "runtime")
            arguments.removeValue(forKey: "documentless")
            result = await attempt()
        }
        if case .error = result, visibleStream?.roomID == roomID {
            arguments.removeValue(forKey: "versionId")
            arguments.removeValue(forKey: "priority")
            result = await attempt()
        }
        return result
    }

    func liveRuntime() async -> LiveRuntime? {
        let reply = await liveReply("return await window.__orionStream?.live?.runtime?.() ?? null;", arguments: [:])
        return reply.flatMap(LiveRuntime.parse)
    }

    func liveBoost(boardScreenID: String) async {
        _ = await liveReply(
            "return await window.__orionStream?.live?.boost?.({boardScreenId}) ?? null;",
            arguments: ["boardScreenId": boardScreenID])
    }

    func liveWarm(roomID: String, targets: [LiveWarmTarget]) async {
        guard visibleStream?.roomID == roomID, !targets.isEmpty else { return }
        let screens: [[String: String]] = targets.map { target in
            var row = ["boardScreenId": target.boardScreenID]
            if let versionID = target.versionID, UUID(uuidString: versionID) != nil {
                row["versionId"] = versionID.lowercased()
            }
            return row
        }
        _ = await liveReply(
            "return await window.__orionStream?.live?.warm?.({roomId, screens}) ?? null;",
            arguments: ["roomId": roomID, "screens": screens])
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
        guard let commander else { return nil }
        return await commander.callString(body, arguments: arguments)
    }
}
