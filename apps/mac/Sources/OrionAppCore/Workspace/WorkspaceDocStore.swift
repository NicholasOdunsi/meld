import Foundation

public struct WorkspaceDoc: Codable, Equatable, Sendable {
    public var title: String
    /// Plain text for search and legacy clients, or Markdown before the first edit.
    public var body: String {
        didSet {
            if body != oldValue {
                html = nil
                richText = nil
            }
        }
    }
    /// Authoritative formatted content. Older drafts decode without this field.
    public var html: String?
    /// RTF from drafts saved by the former Mac editor, retained until opened.
    package var richText: Data?
    public var originalFile: URL?
    public var importFailed: Bool?

    public func updatingContent(body: String, html: String?) -> WorkspaceDoc {
        var updated = self
        updated.body = body
        updated.html = html
        return updated
    }

    /// Waly's revision: new content, and the bot's title when it gave a non-empty one
    /// (it keeps the old title unless the request renamed the doc or changed its topic).
    public func revised(by result: WorkspaceDoc) -> WorkspaceDoc {
        var updated = updatingContent(body: result.body, html: result.html)
        let title = result.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { updated.title = title }
        return updated
    }

    public init(title: String, body: String, html: String? = nil) {
        self.title = title
        self.body = body
        self.html = html
    }
    public static let empty = WorkspaceDoc(title: "", body: "")
}

public struct WorkspaceDocuments: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public var title: String {
            let name = doc.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? "Untitled" : name
        }

        public let id: UUID
        public var doc: WorkspaceDoc
        /// Seconds since 1970. Nil on drafts saved before this was recorded.
        public var updatedAt: Int?
        public init(id: UUID = UUID(), doc: WorkspaceDoc, updatedAt: Int? = nil) {
            self.id = id
            self.doc = doc
            self.updatedAt = updatedAt
        }

        /// The draft is the id and its content. The edit time is bookkeeping, so a snapshot taken
        /// before a save still matches the entry after the time is stamped.
        public static func == (lhs: Entry, rhs: Entry) -> Bool {
            lhs.id == rhs.id && lhs.doc == rhs.doc
        }
    }

    public private(set) var entries: [Entry]
    public private(set) var selectedID: UUID?

    public init() {
        entries = []
        selectedID = nil
    }

    public var selected: Entry? {
        entries.first { $0.id == selectedID } ?? entries.first
    }

    private static func touched() -> Int { Int(Date().timeIntervalSince1970) }

    @discardableResult
    public mutating func append(_ document: WorkspaceDoc) -> Entry {
        let entry = Entry(doc: document, updatedAt: Self.touched())
        entries.append(entry)
        selectedID = entry.id
        return entry
    }

    /// The switcher and keyboard navigation both follow creation order.
    public enum Direction { case next, previous }

    public func neighbor(_ direction: Direction) -> Entry? {
        guard let id = selected?.id, let index = entries.firstIndex(where: { $0.id == id }) else { return nil }
        let offset = direction == .next ? 1 : -1
        return entries[(index + offset + entries.count) % entries.count]
    }

    public func matching(_ query: String) -> [Entry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? entries : entries.filter { $0.title.localizedStandardContains(term) }
    }

    public mutating func newDocument(_ draft: WorkspaceDoc = .empty) {
        let names = Set(entries.map { $0.title.lowercased() })
        var title = "Untitled"
        var suffix = 2
        while names.contains(title.lowercased()) {
            title = "Untitled \(suffix)"
            suffix += 1
        }
        var named = draft
        named.title = title
        append(named)
    }

    public mutating func rename(_ id: UUID, to title: String) -> Bool {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        entries[index].doc.title = name
        entries[index].updatedAt = Self.touched()
        return true
    }

    public mutating func delete(_ id: UUID) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        let wasSelected = selected?.id == id
        entries.remove(at: index)
        if entries.isEmpty {
            newDocument()
        } else if wasSelected {
            selectedID = entries[min(index, entries.count - 1)].id
        }
        return true
    }

    public mutating func select(_ id: UUID) {
        if entries.contains(where: { $0.id == id }) { selectedID = id }
    }

    public mutating func replace(_ entry: Entry, with document: WorkspaceDoc) -> Bool {
        guard let index = entries.firstIndex(of: entry) else { return false }
        entries[index].doc = document
        entries[index].updatedAt = Self.touched()
        return true
    }
}

/// Local project drafts as JSON under Application Support/Orion/Workspaces.
public struct WorkspaceDocStore: Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }

    public static var standard: WorkspaceDocStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return WorkspaceDocStore(root: support.appending(path: "Orion/Workspaces", directoryHint: .isDirectory))
    }

    private func file(_ projectID: String, collection: Bool = false) -> URL {
        let safe = projectID.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? String($0) : "_" }.joined()
        let suffix = collection ? ".documents.json" : ".json"
        return root.appending(path: safe + suffix)
    }

    public func loadDocuments(projectID: String) -> WorkspaceDocuments {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: file(projectID, collection: true)),
           let documents = try? decoder.decode(WorkspaceDocuments.self, from: data) { return documents }
        var documents = WorkspaceDocuments()
        if let data = try? Data(contentsOf: file(projectID)),
           let legacy = try? decoder.decode(WorkspaceDoc.self, from: data), legacy != .empty {
            documents.append(legacy)
        }
        return documents
    }

    public func saveDocuments(_ documents: WorkspaceDocuments, projectID: String) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Keep the legacy pad readable by older versions of Orion.
        try JSONEncoder().encode(documents).write(to: file(projectID, collection: true), options: .atomic)
    }

    public func load(projectID: String) -> WorkspaceDoc {
        loadDocuments(projectID: projectID).selected?.doc ?? .empty
    }

    public func save(_ doc: WorkspaceDoc, projectID: String) throws {
        var documents = loadDocuments(projectID: projectID)
        if let entry = documents.selected {
            _ = documents.replace(entry, with: doc)
        } else {
            documents.append(doc)
        }
        try saveDocuments(documents, projectID: projectID)
    }
}
