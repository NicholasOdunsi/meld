import Foundation

/// One field the live page reports for a picked element. `runs` is set when a text element has several runs.
public struct FieldState: Equatable, Sendable, Decodable {
    public var editable: Bool
    public var value: String?
    public var runs: [String]?

    public init(editable: Bool, value: String?, runs: [String]? = nil) {
        self.editable = editable
        self.value = value
        self.runs = runs
    }
}

private let liveParseFailure = "Something went wrong. Try again."

private struct LiveWire: Decodable {
    let status: String
    let message: String?
    let session: String?
    let document: String?
    let kind: String?
    let files: [String: String]?
    let entry: String?
    let editable: Bool?
    let fields: [String: FieldState]?
    let label: String?
    let tag: String?
    let src: String?
    let canUndo: Bool?
    let canRedo: Bool?
    let reason: String?
    let errors: [String]?
    let runtimeHash: String?
    let versionId: String?
    let boardScreenId: String?
    let width: Double?
    let height: Double?
}

private enum LiveDecoding: Error { case bad }

private func parseLive<T: Decodable>(_ json: String, fallback: T) -> T {
    guard let value = try? JSONDecoder().decode(T.self, from: Data(json.utf8)) else { return fallback }
    return value
}

/// What `live.open` answers.
public enum LiveOpenResult: Equatable, Sendable, Decodable {
    case ok(session: String, document: String?, kind: String, files: [String: String], entry: String, editable: Bool,
            versionID: UUID? = nil, runtimeHash: String? = nil)
    case error(String)

    public static func parse(_ json: String) -> Self { parseLive(json, fallback: .error(liveParseFailure)) }

    public init(from decoder: Decoder) throws {
        let wire = try LiveWire(from: decoder)
        switch wire.status {
        case "ok":
            let versionID = wire.versionId.flatMap(UUID.init(uuidString:))
            guard let session = wire.session, !session.isEmpty,
                  wire.document != nil || versionID != nil,
                  let kind = wire.kind, kind == "html" || kind == "react",
                  let files = wire.files, let entry = wire.entry, let editable = wire.editable else { throw LiveDecoding.bad }
            self = .ok(session: session, document: wire.document, kind: kind, files: files, entry: entry, editable: editable,
                       versionID: versionID, runtimeHash: wire.runtimeHash)
        case "error":
            self = .error(wire.message ?? "")
        default:
            throw LiveDecoding.bad
        }
    }
}

/// What `live.inspect` answers. `fields` is null when the element can't be read. `tag` is the name the element
/// is written with ("img", "div"); older pages leave it out.
public enum LiveInspectResult: Equatable, Sendable, Decodable {
    case ok(fields: [String: FieldState]?, label: String, tag: String? = nil)
    case error(String)

    public static func parse(_ json: String) -> Self { parseLive(json, fallback: .error(liveParseFailure)) }

    public init(from decoder: Decoder) throws {
        let wire = try LiveWire(from: decoder)
        switch wire.status {
        case "ok":
            guard let label = wire.label else { throw LiveDecoding.bad }
            self = .ok(fields: wire.fields, label: label, tag: wire.tag.map { String($0.prefix(64)) })
        case "error":
            self = .error(wire.message ?? "")
        default:
            throw LiveDecoding.bad
        }
    }
}

/// What `live.tweak` and `live.history` answer. `src` is the element's byte range after the edit, or null
/// when that element can't be found again.
public enum LiveTweakResult: Equatable, Sendable, Decodable {
    case ok(document: String, src: String?, canUndo: Bool, canRedo: Bool)
    case blocked(String)
    case error(String)

    public static func parse(_ json: String) -> Self { parseLive(json, fallback: .error(liveParseFailure)) }

    public init(from decoder: Decoder) throws {
        let wire = try LiveWire(from: decoder)
        switch wire.status {
        case "ok":
            guard let document = wire.document, let canUndo = wire.canUndo, let canRedo = wire.canRedo else { throw LiveDecoding.bad }
            self = .ok(document: document, src: wire.src, canUndo: canUndo, canRedo: canRedo)
        case "blocked":
            guard let reason = wire.reason, reason == "not-found" || reason == "not-literal" else { throw LiveDecoding.bad }
            self = .blocked(reason)
        case "error":
            self = .error(wire.message ?? "")
        default:
            throw LiveDecoding.bad
        }
    }
}

/// What `live.setCode` answers.
public enum LiveCodeResult: Equatable, Sendable, Decodable {
    case ok(document: String)
    case compileError([String])
    case error(String)

    public static func parse(_ json: String) -> Self { parseLive(json, fallback: .error(liveParseFailure)) }

    public init(from decoder: Decoder) throws {
        let wire = try LiveWire(from: decoder)
        switch wire.status {
        case "ok":
            guard let document = wire.document else { throw LiveDecoding.bad }
            self = .ok(document: document)
        case "compile-error":
            guard let errors = wire.errors else { throw LiveDecoding.bad }
            self = .compileError(errors)
        case "error":
            self = .error(wire.message ?? "")
        default:
            throw LiveDecoding.bad
        }
    }
}

/// What `live.close` answers.
public enum LiveCloseResult: Equatable, Sendable, Decodable {
    case saved(versionID: String)
    case unchanged
    case conflict
    case error(String)

    public static func parse(_ json: String) -> Self { parseLive(json, fallback: .error(liveParseFailure)) }

    public init(from decoder: Decoder) throws {
        let wire = try LiveWire(from: decoder)
        switch wire.status {
        case "saved":
            guard let version = wire.versionId, !version.isEmpty else { throw LiveDecoding.bad }
            self = .saved(versionID: version)
        case "unchanged":
            self = .unchanged
        case "conflict":
            self = .conflict
        case "error":
            self = .error(wire.message ?? "")
        default:
            throw LiveDecoding.bad
        }
    }
}

/// What `live.paste` answers.
public enum LivePasteResult: Equatable, Sendable, Decodable {
    case created(boardScreenID: String, width: Double, height: Double)
    case error(String)

    public static func parse(_ json: String) -> Self { parseLive(json, fallback: .error(liveParseFailure)) }

    public init(from decoder: Decoder) throws {
        let wire = try LiveWire(from: decoder)
        switch wire.status {
        case "created":
            guard let id = wire.boardScreenId, !id.isEmpty,
                  let width = wire.width, let height = wire.height, width.isFinite, height.isFinite else { throw LiveDecoding.bad }
            self = .created(boardScreenID: id, width: width, height: height)
        case "error":
            self = .error(wire.message ?? "")
        default:
            throw LiveDecoding.bad
        }
    }
}
