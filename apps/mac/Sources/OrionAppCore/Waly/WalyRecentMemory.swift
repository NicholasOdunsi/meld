import Foundation

/// The last few things Waly was asked to do in a project, so "no, I meant…" has something to refer to.
@MainActor
public final class WalyRecentMemory {
    public static let shared = WalyRecentMemory()
    public static let limit = 3

    private var byProject: [String: [WalyRecentRequest]] = [:]

    public init() {}

    public func recent(projectID: String) -> [WalyRecentRequest] {
        byProject[projectID] ?? []
    }

    /// A second note for the same request replaces the previous one.
    public func record(projectID: String, request: String, did: String) {
        let spoken = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty else { return }
        var items = byProject[projectID] ?? []
        let note = WalyRecentRequest(request: String(spoken.prefix(200)), did: String(did.prefix(200)))
        if let index = items.lastIndex(where: { $0.request == note.request }) {
            items[index] = note
        } else {
            items.append(note)
        }
        if items.count > Self.limit { items.removeFirst(items.count - Self.limit) }
        byProject[projectID] = items
    }
}
