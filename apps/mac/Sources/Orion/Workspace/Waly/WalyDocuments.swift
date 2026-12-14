import Foundation
import OrionAppCore

@MainActor
enum WalyDocuments {
    static func write(_ request: String, edit: Bool, roomID: String, frame: FrameModel,
                      model: WorkspaceModel, waly: WalyController, session: Int, reports: Bool = true) async {
        /// The job is still wanted: no esc, same project. A new summon doesn't stop it.
        func wanted() -> Bool { !Task.isCancelled && !waly.isStopped(session) && frame.visibleStream?.roomID == roomID }
        /// Waly's bubble still belongs to this job (nothing newer was asked).
        func owns() -> Bool { waly.isCurrent(session) && !waly.isStopped(session) }
        func current() -> Bool { wanted() && owns() }
        defer { waly.endJob(session: session) }
        func fail(_ text: String) {
            waly.noteJobFailure(session: session, text)
            guard reports, current() else { return }
            waly.say(.init(text: text, style: .bubble))
            waly.apply(.needsYou)
        }
        guard wanted() else { return }
        model.dismissWalyActions()
        guard model.panes.tools.contains(.docs) || model.panes.tools.count < PaneLayout.maxPanes else {
            fail("Close a pane to make room for Docs.")
            return
        }
        guard await model.docs.flush(), wanted() else {
            fail("Couldn’t save the open document. Try again.")
            return
        }
        let original = edit ? model.docs.current : nil
        if edit {
            guard let original, original.doc != .empty, model.panes.tools.contains(.docs),
                  model.droppedFile == nil, model.droppedText == nil else {
                fail("Open the draft you want me to edit in Docs, then try again.")
                return
            }
        }

        if let original, let format = SelectionFormat(request),
           let revised = await model.docs.editor?.formattedSelection(format, in: original) {
            guard wanted() else { return }
            guard model.droppedFile == nil, model.droppedText == nil, model.docs.current == original,
                  model.docs.replace(original, with: revised) else {
                fail(model.docs.saveError ?? "The open draft changed. Select the text and try again.")
                return
            }
            model.walyDocUndo = .init(previous: original, applied: .init(id: original.id, doc: revised))
            if owns() { waly.apply(.needsYou) }
            return
        }
        guard wanted() else { return }
        let started = ContinuousClock.now
        func progress() -> String {
            WalyProgress.text(edit ? "Revising your doc…" : "Writing your doc…", elapsed: .now - started, typical: "under a minute")
        }
        if !waly.jobs.running.contains(where: { $0.session == session }) {
            waly.beginJob(session: session, title: "your doc", tool: edit ? "edit_doc" : "write_doc",
                          targets: [], progress: progress())
        }
        if owns() { waly.apply(.working) }
        waly.noteJobProgress(session: session, progress(), speak: true)
        let start = await frame.startWalyDoc(roomID: roomID, request: request, current: original?.doc)
        guard wanted() else { return }
        guard case .queued(let taskID) = start else {
            if case .failed(let message) = start { fail(message) }
            else { fail("I couldn’t start writing the document. Try again.") }
            return
        }

        let deadline = ContinuousClock.now + .seconds(180)
        while wanted(), ContinuousClock.now < deadline {
            let status = await frame.walyDocStatus(roomID: roomID, taskID: taskID)
            guard wanted() else { return }
            switch status {
            case .ready(let generated):
                guard await model.docs.flush(), wanted() else {
                    fail("Couldn’t save the open document. Try again.")
                    return
                }
                if let original {
                    guard model.docs.current == original, model.droppedFile == nil, model.droppedText == nil else {
                        fail("The open draft changed while I was writing. Ask me again to revise the latest draft.")
                        return
                    }
                    let revised = original.doc.revised(by: generated)
                    guard model.docs.replace(original, with: revised) else {
                        fail(model.docs.saveError ?? "I couldn’t save the revision.")
                        return
                    }
                    model.walyDocUndo = .init(previous: original, applied: .init(id: original.id, doc: revised))
                    model.request(.docs)
                    if owns() { waly.apply(.needsYou) } else if reports { quietlyAnnounce("Updated “\(revised.title)” in Docs") }
                } else {
                    guard model.docs.create(generated) else {
                        fail(model.docs.saveError ?? "I couldn’t save the new document.")
                        return
                    }
                    model.droppedFile = nil
                    model.droppedText = nil
                    model.request(.docs)
                    let opened = model.panes.tools.contains(.docs)
                    let note = opened ? "Wrote “\(generated.title)” in Docs" : "Saved “\(generated.title)”. Open Docs to read it."
                    if owns() {
                        if reports {
                            waly.say(.pill(note))
                            waly.apply(.done)
                        }
                    } else if reports {
                        quietlyAnnounce(note)
                    }
                }
                return
            case .failed(let message):
                fail(message)
                return
            case .queued, .pending:
                try? await Task.sleep(for: .seconds(2))
                waly.noteJobProgress(session: session, progress(), speak: false)
            }
        }
        fail("The document took too long to finish. Try again.")
        /// A job finished after you asked Waly something else: a short note, only if Waly is free.
        func quietlyAnnounce(_ text: String) {
            if !waly.state.isListening, waly.state != .working { waly.say(.pill(text)) }
        }
    }

    static func undo(model: WorkspaceModel, waly: WalyController) {
        guard let undo = model.walyDocUndo else { return }
        model.walyDocUndo = nil
        let restored = model.docs.current == undo.applied && model.docs.replace(undo.applied, with: undo.previous.doc)
        if restored {
            waly.say(.pill("Restored the previous draft"))
            waly.apply(.done)
        } else {
            waly.say(.init(text: model.docs.saveError ?? "The draft has changed since Waly’s edit.", style: .bubble))
        }
    }
}
