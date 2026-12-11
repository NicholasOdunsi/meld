import Foundation
import Observation
import OrionAppCore

/// The writing pad and Waly edit the same project drafts on the main actor.
@MainActor @Observable
final class WorkspaceDocsModel {
    private let projectID: String
    private let store: WorkspaceDocStore
    private(set) var documents: WorkspaceDocuments
    private(set) var saveError: String?

    private var importing: Set<UUID> = []
    var focusRequest: UUID?
    var isImporting: Bool { current.map { importing.contains($0.id) } ?? false }

    var current: WorkspaceDocuments.Entry? { documents.selected }

    init(projectID: String, store: WorkspaceDocStore = .standard) {
        self.projectID = projectID
        self.store = store
        var loaded = projectID.isEmpty ? WorkspaceDocuments() : store.loadDocuments(projectID: projectID)
        if loaded.entries.isEmpty { loaded.append(.empty) }
        documents = loaded
    }

    /// Keep the source independently of chat uploads, including scans and failed imports.
    func importFile(_ url: URL) -> Bool {
        guard DocumentImporter.supports(url) else { return false }
        var draft = WorkspaceDoc(title: url.deletingPathExtension().lastPathComponent, body: "")
        draft.originalFile = url
        guard create(draft), let entry = current else { return false }
        importing.insert(entry.id)
        let destination = store.root.appending(path: "Originals").appending(path: entry.id.uuidString)
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                DocumentImporter.read(entry.doc, from: url, into: destination)
            }.value
            importing.remove(entry.id)
            if replace(entry, with: result), current?.id == entry.id {
                focusRequest = entry.id
            }
        }
        return true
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
