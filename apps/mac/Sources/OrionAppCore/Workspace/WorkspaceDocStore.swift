import Foundation

public struct WorkspaceDoc: Codable, Equatable, Sendable {
    public var title: String
    public var body: String
    public init(title: String, body: String) { self.title = title; self.body = body }
    public static let empty = WorkspaceDoc(title: "", body: "")
}

/// One writing pad per project, as JSON under Application Support/Orion/Workspaces.
public struct WorkspaceDocStore: Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }

    public static var standard: WorkspaceDocStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return WorkspaceDocStore(root: support.appending(path: "Orion/Workspaces", directoryHint: .isDirectory))
    }

    private func file(_ projectID: String) -> URL {
        let safe = projectID.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? String($0) : "_" }.joined()
        return root.appending(path: "\(safe).json")
    }

    public func load(projectID: String) -> WorkspaceDoc {
        guard let data = try? Data(contentsOf: file(projectID)),
              let doc = try? JSONDecoder().decode(WorkspaceDoc.self, from: data) else { return .empty }
        return doc
    }

    public func save(_ doc: WorkspaceDoc, projectID: String) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(doc).write(to: file(projectID), options: .atomic)
    }
}
