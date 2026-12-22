import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct WalyReviewProbes3 {
    private func layout(_ waly: WalyController) -> WalyCapsuleLayout {
        .init(state: waly.state, chat: waly.chatOpen, list: waly.listOpen, hasItems: !WalyWorkItem.items(waly.jobs).isEmpty)
    }

    /// Planner narrates, runs show_site, and the site isn't running: Waly is waiting for the owner.
    @Test func waitingForTheOwner() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = WorkspaceModel(projectID: "project", docStore: WorkspaceDocStore(root: root))
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.onSend = { [weak waly] text, _ in
            guard let waly else { return }
            let session = waly.session
            waly.beginPlanning(session: session, request: text)
            waly.noteJobProgress(session: session, "Opening your site on Canvas", speak: false)
            model.developmentSetup = .siteNotRunning
            waly.applyOwned(.needsYou, session: session)
            WalyAgent.report([WalyStepRecord(tool: "show_site", ok: true, detail: "The site isn't running yet.")],
                             session: session, model: model, waly: waly)
        }
        await waly.expandChat(); waly.draft = "Show my site and tidy the doc"; waly.sendDraft()
        await waly.settle(); waly.collapse()
        print("PROBE3 waiting on the owner: state=\(waly.state) layout=\(layout(waly)) items=\(WalyWorkItem.items(waly.jobs).map(\.status))")
        waly.tap(); await waly.settle(); waly.cancel()
        print("PROBE3 after ⌥ then Esc: state=\(waly.state) layout=\(layout(waly)) items=\(WalyWorkItem.items(waly.jobs).map(\.status))")
    }

    /// Planner fails, the request goes to Orion's chat instead, and Orion works on it.
    @Test func fallbackToOrionChat() async {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.onSend = { [weak waly] _, _ in
            guard let waly else { return }
            let session = waly.session
            waly.endJob(session: session) // WalyAgent.run, .taskFailed
            waly.noteJobProgress(session: session, "Working…", speak: false) // sendToWaly
            waly.applyOwned(.working, session: session)
            waly.track(knownMessageIDs: [], session: session)
        }
        await waly.expandChat(); waly.draft = "Rework the hero"; waly.sendDraft()
        await waly.settle(); waly.collapse()
        print("PROBE3 Orion working on a chat request: state=\(waly.state) layout=\(layout(waly)) items=\(WalyWorkItem.items(waly.jobs).count)")
    }
}
