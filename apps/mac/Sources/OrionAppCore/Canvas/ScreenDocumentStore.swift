import Foundation

public struct CachedScreenDocument: Codable, Sendable, Equatable {
    public let runtimeHash: String
    public let document: String
    public let kind: String
    public let files: [String: String]
    public let entry: String
    public let editable: Bool

    public init(runtimeHash: String, document: String, kind: String, files: [String: String], entry: String, editable: Bool) {
        self.runtimeHash = runtimeHash
        self.document = document
        self.kind = kind
        self.files = files
        self.entry = entry
        self.editable = editable
    }
}

public actor ScreenDocumentStore {
    public static let shared = ScreenDocumentStore()
    private let directory: URL
    private let limit: Int

    public init(directory: URL = URL.cachesDirectory.appending(path: "Orion/Screens"), limit: Int = 200 * 1024 * 1024) {
        self.directory = directory
        self.limit = limit
    }

    public func read(versionID: UUID) -> CachedScreenDocument? {
        let url = directory.appending(path: versionID.uuidString + ".json")
        guard let data = try? Data(contentsOf: url),
              let page = try? JSONDecoder().decode(CachedScreenDocument.self, from: data) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return page
    }

    public func save(_ page: CachedScreenDocument, versionID: UUID) {
        guard let data = try? JSONEncoder().encode(page), data.count <= limit else { return }
        let url = directory.appending(path: versionID.uuidString + ".json")
        try? writeCacheFile(data, to: url, maxBytes: limit)
    }
}

/// Both stores keep the newest files. A screen read also updates its modification date.
func writeCacheFile(_ data: Data, to url: URL, maxBytes: Int = .max, maxFiles: Int = .max) throws {
    let directory = url.deletingLastPathComponent()
    let manager = FileManager.default
    try manager.createDirectory(at: directory, withIntermediateDirectories: true)
    try data.write(to: url, options: .atomic)
    let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
    let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        .compactMap { file -> (url: URL, size: Int, date: Date)? in
            guard file.pathExtension == url.pathExtension,
                  let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { return nil }
            return (file, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }.sorted { $0.date < $1.date }
    var count = files.count
    var bytes = files.reduce(0) { $0 + $1.size }
    for file in files {
        guard bytes > maxBytes || count > maxFiles else { break }
        try manager.removeItem(at: file.url)
        bytes -= file.size
        count -= 1
    }
}
