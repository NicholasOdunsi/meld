import Foundation
import OrionAppCore

/// Try the site directly. Only an unreachable site or a missing route needs the page.
@MainActor
final class BoardHTTPSource: BoardSource {
    private let http: CanvasHTTP
    private weak var page: (any BoardSource)?

    init(http: CanvasHTTP, page: any BoardSource) {
        self.http = http
        self.page = page
    }

    func readBoard(roomID: String) async -> BoardReadResult {
        switch await http.request(roomID: roomID, path: "board") {
        case .reply(let json): BoardReadResult.parse(json)
        case .usePage: await page?.readBoard(roomID: roomID) ?? .failed
        case .failed: .failed
        }
    }

    func saveBoard(roomID: String, expectedRevision: Int, document: Data) async -> BoardSaveResult {
        guard let raw = String(data: document, encoding: .utf8),
              let body = try? JSONSerialization.data(withJSONObject: [
                  "expectedRevision": expectedRevision, "document": raw,
              ]) else { return .failed }
        switch await http.request(roomID: roomID, path: "board", body: body) {
        case .reply(let json): return BoardSaveResult.parse(json)
        case .usePage:
            return await page?.saveBoard(roomID: roomID, expectedRevision: expectedRevision, document: document) ?? .failed
        case .failed: return .failed
        }
    }

    func setItemsDeleted(roomID: String, screenIDs: [String], flowIDs: [String], deleted: Bool) async -> Bool {
        guard let body = try? JSONSerialization.data(withJSONObject: [
            "screenIds": screenIDs, "flowIds": flowIDs, "deleted": deleted,
        ]) else { return false }
        guard case .reply(let json) = await http.request(roomID: roomID, path: "board/items", body: body),
              let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return false }
        return object["status"] as? String == "ok"
    }
}

/// Keeps a board's deleted screens and flows, and the requests the server still owes, across launches.
/// Keyed by site, account and chat, so another account (or the dev site) never sees them.
@MainActor
final class BoardItemSyncStore: BoardItemStorage {
    private let defaults: UserDefaults
    private let roomID: String
    private let site: String
    /// The signed-in account, once known.
    private let account: () -> String?

    init(defaults: UserDefaults, site: String, roomID: String, account: @escaping () -> String?) {
        self.defaults = defaults
        self.site = site
        self.roomID = roomID
        self.account = account
    }

    static func key(site: String, account: String, roomID: String) -> String {
        "orion.boardItems.\(site.lowercased()).\(account.lowercased()).\(roomID.lowercased())"
    }

    private var key: String? { account().map { Self.key(site: site, account: $0, roomID: roomID) } }

    func load() -> BoardItemSync? {
        guard let key else { return nil }
        guard let data = defaults.data(forKey: key),
              let items = try? JSONDecoder().decode(BoardItemSync.self, from: data) else { return BoardItemSync() }
        return items
    }

    func save(_ items: BoardItemSync) {
        guard let key else { return }
        if items == BoardItemSync() {
            defaults.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: key)
        }
    }
}
