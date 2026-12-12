import Foundation
import OrionAppCore

@MainActor
enum WalyDocuments {
    static func write(_ request: String, edit: Bool, roomID: String, frame: FrameModel,
                      model: WorkspaceModel, waly: WalyController, session: Int) async {
        func current() -> Bool {
            !Task.isCancelled && waly.isCurrent(session) && frame.visibleStream?.roomID == roomID
        }
        func fail(_ text: String) {
            guard current() else { return }
            waly.say(.init(text: text, style: .bubble))
            waly.apply(.needsYou)
        }
        guard current() else { return }
        model.dismissWalyActions()
        guard model.panes.tools.contains(.docs) || model.panes.tools.count < PaneLayout.maxPanes else {
            fail("Close a pane to make room for Docs.")
            return
        }
        guard await model.docs.flush(), current() else {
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
            guard current() else { return }
            guard model.droppedFile == nil, model.droppedText == nil, model.docs.current == original,
                  model.docs.replace(original, with: revised) else {
                fail(model.docs.saveError ?? "The open draft changed. Select the text and try again.")
                return
            }
            model.walyDocUndo = .init(previous: original, applied: .init(id: original.id, doc: revised))
            waly.apply(.needsYou)
            return
        }
        guard current() else { return }
        waly.apply(.working)
        let started = ContinuousClock.now
        func progress() -> String {
            WalyProgress.text(edit ? "Revising your doc…" : "Writing your doc…", elapsed: .now - started, typical: "under a minute")
        }
        waly.say(.init(text: progress(), style: .bubble))
        let start = await frame.startWalyDoc(roomID: roomID, request: request, current: original?.doc)
        guard current() else { return }
        guard case .queued(let taskID) = start else {
            if case .failed(let message) = start { fail(message) }
            else { fail("I couldn’t start writing the document. Try again.") }
            return
        }

        let deadline = ContinuousClock.now + .seconds(180)
        while current(), ContinuousClock.now < deadline {
            let status = await frame.walyDocStatus(roomID: roomID, taskID: taskID)
            guard current() else { return }
            switch status {
            case .ready(let generated):
                guard await model.docs.flush(), current() else {
                    fail("Couldn’t save the open document. Try again.")
                    return
                }
                if let original {
                    guard model.docs.current == original, model.droppedFile == nil, model.droppedText == nil else {
                        fail("The open draft changed while I was writing. Ask me again to revise the latest draft.")
                        return
                    }
                    let revised = original.doc.updatingContent(body: generated.body, html: generated.html)
                    guard model.docs.replace(original, with: revised) else {
                        fail(model.docs.saveError ?? "I couldn’t save the revision.")
                        return
                    }
                    model.walyDocUndo = .init(previous: original, applied: .init(id: original.id, doc: revised))
                    model.request(.docs)
                    waly.apply(.needsYou)
                } else {
                    guard model.docs.create(generated) else {
                        fail(model.docs.saveError ?? "I couldn’t save the new document.")
                        return
                    }
                    model.droppedFile = nil
                    model.droppedText = nil
                    model.request(.docs)
                    let opened = model.panes.tools.contains(.docs)
                    waly.say(.pill(opened ? "Wrote “\(generated.title)” in Docs" : "Saved “\(generated.title)”. Open Docs to read it."))
                    waly.apply(.done)
                }
                return
            case .failed(let message):
                fail(message)
                return
            case .queued, .pending:
                try? await Task.sleep(for: .seconds(2))
                if current() { waly.updateProgress(progress()) }
            }
        }
        fail("The document took too long to finish. Try again.")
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
