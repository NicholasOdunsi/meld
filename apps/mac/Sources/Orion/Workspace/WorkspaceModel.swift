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
    /// Item dropped into Docs; Task 4 shows it in QuickLook.
    var droppedFile: URL?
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

    func close(_ tool: WorkspaceTool) {
        panes.close(tool)
        if focused == tool { focused = nil }
        if tool == .docs { droppedFile = nil }
    }

    func clearFocus() { focused = nil }
}
