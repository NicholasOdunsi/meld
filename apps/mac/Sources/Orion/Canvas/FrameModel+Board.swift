import Foundation
import OrionAppCore

/// Where a native board is read from and saved to.
@MainActor
protocol BoardSource: AnyObject {
    func readBoard(roomID: String) async -> BoardReadResult
    func saveBoard(roomID: String, expectedRevision: Int, document: Data) async -> BoardSaveResult
}

/// The page already open for this project does the reading and saving, through the
/// same server actions the web Canvas uses.
extension FrameModel: BoardSource {
    func readBoard(roomID: String) async -> BoardReadResult {
        guard visibleStream?.roomID == roomID, let commander else { return .failed }
        let reply = await commander.callString(
            "return await window.__orionStream?.readBoard?.({roomId}) ?? null;",
            arguments: ["roomId": roomID]
        )
        return reply.map(BoardReadResult.parse) ?? .failed
    }

    func saveBoard(roomID: String, expectedRevision: Int, document: Data) async -> BoardSaveResult {
        guard visibleStream?.roomID == roomID, let commander else { return .failed }
        let reply = await commander.callString(
            "return await window.__orionStream?.saveBoard?.({roomId, expectedRevision, document}) ?? null;",
            arguments: ["roomId": roomID, "expectedRevision": expectedRevision, "document": String(decoding: document, as: UTF8.self)]
        )
        return reply.map(BoardSaveResult.parse) ?? .failed
    }

    /// No answer from the page (another chat showing, or the page reloading) is `.pending`,
    /// so the caller keeps polling the way the web path does for an unavailable board.
    func walyDrawingResult(roomID: String, taskID: String) async -> WalyDrawingFetch {
        guard visibleStream?.roomID == roomID, let commander else { return .pending }
        let reply = await commander.callString(
            "return await window.__orionStream?.walyDrawingResult?.({roomId, taskId}) ?? null;",
            arguments: ["roomId": roomID, "taskId": taskID]
        )
        return reply.map(WalyDrawingFetch.parse) ?? .pending
    }
}
