import AppKit
import Observation
import OrionAppCore

/// The writing pad and Waly edit the same project drafts on the main actor.
@MainActor @Observable
final class WorkspaceDocsModel {
    @ObservationIgnored weak var editor: DocumentEditor.Coordinator?
    // An untouched startup pad is only a placeholder until shown or saved.
    private var placeholderID: UUID?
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
        if loaded.entries.isEmpty { placeholderID = loaded.append(.empty).id }
        Self.restoreFormatting(in: &loaded)
        documents = loaded
    }

    private static func restoreFormatting(in drafts: inout WorkspaceDocuments) {
        guard let entry = drafts.selected, entry.doc.html == nil, let rtf = entry.doc.richText,
              let text = NSAttributedString(rtf: rtf, documentAttributes: nil),
              text.string == entry.doc.body else { return }
        let html = RichFileImport.render(text)
        guard !Task.isCancelled, !html.isEmpty else { return }
        var doc = entry.doc
        doc.html = html
        doc.richText = nil
        _ = drafts.replace(entry, with: doc)
    }

    func attach(_ coordinator: DocumentEditor.Coordinator) {
        editor = coordinator
        placeholderID = nil
    }

    func flush() async -> Bool {
        do {
            return try await editor?.flush() ?? true
        } catch {
            saveError = "Couldn’t finish saving this document. Try again."
            return false
        }
    }

    func afterFlush(_ action: @escaping @MainActor () -> Void) {
        guard editor != nil else {
            action()
            return
        }
        Task {
            guard await flush() else { return }
            action()
        }
    }

    func select(_ id: UUID) {
        guard id != current?.id else { return }
        afterFlush { [self] in
            var next = documents
            next.select(id)
            if next != documents { _ = save(next) }
        }
    }

    /// Selects a draft immediately, after the caller has already flushed the editor.
    /// `select` waits for its own flush, which races an edit that starts on the next line.
    @discardableResult
    func selectNow(_ id: UUID) -> Bool {
        guard documents.entries.contains(where: { $0.id == id }) else { return false }
        guard id != current?.id else { return true }
        var next = documents
        next.select(id)
        return save(next)
    }

    func cycle(_ direction: WorkspaceDocuments.Direction) {
        if let entry = documents.neighbor(direction) { select(entry.id) }
    }

    func newDocument() {
        afterFlush { [self] in
            var next = documents
            next.newDocument()
            _ = save(next)
        }
    }

    func rename(_ id: UUID, to name: String) {
        afterFlush { [self] in
            var next = documents
            if next.rename(id, to: name) { _ = save(next) }
        }
    }

    func delete(_ id: UUID) {
        afterFlush { [self] in
            var next = documents
            if next.delete(id) { _ = save(next) }
        }
    }

    /// Called after flushing the editor, or when no editor is mounted.
    @discardableResult
    func create(_ document: WorkspaceDoc) -> Bool {
        var next = placeholderID == current?.id ? WorkspaceDocuments() : documents
        if document.title.isEmpty {
            next.newDocument(document)
        } else {
            next.append(document)
        }
        return save(next)
    }

    @discardableResult
    func replace(_ entry: WorkspaceDocuments.Entry, with document: WorkspaceDoc) -> Bool {
        var next = documents
        guard next.replace(entry, with: document) else { return false }
        return save(next)
    }

    private func save(_ updated: WorkspaceDocuments) -> Bool {
        var next = updated
        let switching = next.selectedID != documents.selectedID
        if switching { Self.restoreFormatting(in: &next) }
        guard !projectID.isEmpty else { return false }
        do {
            try store.saveDocuments(next, projectID: projectID)
            if switching { focusRequest = next.selectedID }
            placeholderID = nil
            documents = next
            saveError = nil
            return true
        } catch {
            saveError = "Couldn’t save this document. Try again."
            return false
        }
    }
}
