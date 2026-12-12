import Foundation

/// What the page's `readBoard` handler answers (a JSON string).
public enum BoardReadResult: Equatable, Sendable {
    case ok(revision: Int, document: BoardDocument)
    case failed

    private struct Wire: Decodable {
        let status: String
        let revision: Int?
        let elements: [BoardElement]?
        let screens: [BoardScreen]?
    }

    public static func parse(_ json: String) -> BoardReadResult {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: Data(json.utf8)), wire.status == "ok",
              let revision = wire.revision, revision >= 0,
              let document = try? BoardDocument.validated(elements: wire.elements ?? [], screens: wire.screens ?? []) else {
            return .failed
        }
        return .ok(revision: revision, document: document)
    }
}

/// What the page's `saveBoard` handler answers (a JSON string).
public enum BoardSaveResult: Equatable, Sendable {
    case saved(revision: Int)
    case conflict(revision: Int)
    case failed

    private struct Wire: Decodable {
        let status: String
        let revision: Int?
    }

    public static func parse(_ json: String) -> BoardSaveResult {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: Data(json.utf8)) else { return .failed }
        switch (wire.status, wire.revision) {
        case ("saved", let revision?): return .saved(revision: revision)
        case ("conflict", let revision?): return .conflict(revision: revision)
        default: return .failed
        }
    }
}
