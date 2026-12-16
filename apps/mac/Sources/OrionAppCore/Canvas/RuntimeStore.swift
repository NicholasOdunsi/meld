import CryptoKit
import Foundation

public struct LiveRuntime: Decodable, Sendable {
    public let hash: String
    public let js: String
    private let status: String

    public static func bundled(_ data: Data) -> Self? {
        guard !data.isEmpty, let js = String(data: data, encoding: .utf8) else { return nil }
        return Self(hash: RuntimeStore.digest(data), js: js, status: "ok")
    }

    public static func parse(_ json: String) -> Self? {
        let reply = try? JSONDecoder().decode(Self.self, from: Data(json.utf8))
        return reply?.status == "ok" ? reply : nil
    }
}

public actor RuntimeStore {
    public static let shared = RuntimeStore()
    private let directory: URL
    private var bad: Set<String> = []
    private var pending: [String: Task<Bool, Never>] = [:]
    private var verified: [String: Data] = [:]

    public init(directory: URL = URL.applicationSupportDirectory.appending(path: "Orion/Runtime")) {
        self.directory = directory
    }

    public func reject(_ hash: String) { bad.insert(hash) }

    private func file(_ hash: String) -> URL? {
        guard !bad.contains(hash), hash.utf8.count == 64,
              hash.allSatisfy({ "0123456789abcdef".contains($0) }) else { return nil }
        return directory.appending(path: hash + ".js")
    }

    public func contains(_ hash: String) -> Bool {
        guard let url = file(hash) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// Checked once per run, then kept: a flow asks for the same bundle once per screen.
    public func data(for hash: String) -> Data? {
        guard let url = file(hash) else { return nil }
        if let data = verified[hash] { return data }
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard Self.digest(data) == hash else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        verified = [hash: data]
        return data
    }

    public func ensure(_ hash: String, fetch: @escaping @MainActor @Sendable () async -> LiveRuntime?) async -> Bool {
        guard let url = file(hash) else { return false }
        if contains(hash) { return true }
        if let task = pending[hash] { return await task.value }
        let task = Task {
            guard let runtime = await fetch(), runtime.hash == hash else { return false }
            let data = Data(runtime.js.utf8)
            guard Self.digest(data) == hash, !bad.contains(hash) else { return false }
            do {
                try writeCacheFile(data, to: url, maxFiles: 2)
                return true
            } catch {
                return false
            }
        }
        pending[hash] = task
        defer { pending[hash] = nil }
        return await task.value
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
