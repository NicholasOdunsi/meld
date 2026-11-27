import Foundation
import Observation
import OrionAppCore

typealias WalyMessage = WalyReply

/// One project's workspace: open panes, which pane has keyboard focus, and what Waly is saying.
@MainActor @Observable
final class WorkspaceModel {
    var panes = WorkspacePanes()
    var focused: WorkspaceTool?
    private(set) var flashing: WorkspaceTool?
    var waly: WalyMessage?
    /// File or text currently previewed in Docs.
    var droppedFile: URL?
    var droppedText: String?
    /// URL the Browser pane should show next.
    var browserURL: URL?
    /// Attachment IDs staged for Waly's next request (Part 2 sends them).
    var pendingAttachmentIDs: [String] = []
    /// Where each open pane sits (workspace coordinates) and how to take its picture.
    var paneRects: [WorkspaceTool: CGRect] = [:]
    var captures: [WorkspaceTool: WalyPaneCapture] = [:]

    func request(_ tool: WorkspaceTool) {
        switch panes.request(tool) {
        case .flash(let tool):
            flashing = tool
            Task { try? await Task.sleep(for: .milliseconds(700)); if flashing == tool { flashing = nil } }
        case .full, .open, .ignore:
            break
        }
    }

    func receive(_ item: DroppedItem) {
        switch item {
        case .file(let url):
            droppedFile = url
            droppedText = nil
        case .githubRepo(_, _, let url), .webLink(let url):
            browserURL = url
        case .text(let text):
            guard !text.isEmpty else { return }
            droppedFile = nil
            droppedText = text
        }
        if !panes.tools.contains(item.tool) { request(item.tool) }
        waly = WalyMessage(text: "What do you want me to do with \(item.displayName)?", style: .bubble)
    }

    /// Waly's question about the last drop, handed over once (Waly shows it on the next summon).
    func takeWalyQuestion() -> WalyMessage? {
        defer { waly = nil }
        return waly
    }

    func close(_ tool: WorkspaceTool) {
        panes.close(tool)
        paneRects[tool] = nil
        captures[tool] = nil
        if focused == tool { focused = nil }
        if tool == .docs {
            droppedFile = nil
            droppedText = nil
        }
    }

    func clearFocus() { focused = nil }
}
