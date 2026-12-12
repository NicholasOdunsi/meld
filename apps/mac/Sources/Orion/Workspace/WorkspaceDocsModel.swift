import Foundation
import Observation
import OrionAppCore

/// The writing pad and Waly edit the same project drafts on the main actor.
@MainActor @Observable
final class WorkspaceDocsModel {
    @ObservationIgnored weak var editor: DocumentEditor.Coordinator?
    private let projectID: String
    private let store: WorkspaceDocStore
    var originalsDirectory: URL { store.root.appending(path: "Originals") }
    @ObservationIgnored var focusRequest: UUID?
    private(set) var documents: WorkspaceDocuments
    private(set) var saveError: String?

    var current: WorkspaceDocuments.Entry? { documents.selected }

    init(projectID: String, store: WorkspaceDocStore = .standard) {
        self.projectID = projectID
        self.store = store
        var loaded = projectID.isEmpty ? WorkspaceDocuments() : store.loadDocuments(projectID: projectID)
        if loaded.entries.isEmpty { loaded.append(.empty) }
        documents = loaded
    }

    func select(_ id: UUID) {
        var next = documents
        next.select(id)
        if next != documents { _ = save(next) }
    }

    @discardableResult
    func create(_ document: WorkspaceDoc) -> Bool {
        let isBlankPad = documents.entries.count == 1 && documents.selected?.doc == .empty
        var next = isBlankPad ? WorkspaceDocuments() : documents
        next.append(document)
        return save(next)
    }

    @discardableResult
    func replace(_ entry: WorkspaceDocuments.Entry, with document: WorkspaceDoc) -> Bool {
        var next = documents
        guard next.replace(entry, with: document) else { return false }
        return save(next)
    }

    private func save(_ next: WorkspaceDocuments) -> Bool {
        guard !projectID.isEmpty else { return false }
        do {
            try store.saveDocuments(next, projectID: projectID)
            documents = next
            saveError = nil
            return true
        } catch {
            saveError = "Couldn’t save this document. Try again."
            return false
        }
    }
}
