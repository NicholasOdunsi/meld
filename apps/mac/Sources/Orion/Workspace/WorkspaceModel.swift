import Foundation
import Observation
import OrionAppCore

struct WalyMessage: Equatable {
    enum Style: Equatable { case bubble, pill }
    let text: String
    let style: Style
}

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

    func close(_ tool: WorkspaceTool) {
        panes.close(tool)
        if focused == tool { focused = nil }
        if tool == .docs {
            droppedFile = nil
            droppedText = nil
        }
    }

    func clearFocus() { focused = nil }
}
