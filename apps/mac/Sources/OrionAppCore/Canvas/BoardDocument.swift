import Foundation

public struct BoardScreen: Codable, Equatable, Sendable {
    public var id: String
    public var rev: Int
    public var html: String
    public var snapshot: Bool?
    public init(id: String, rev: Int, html: String, snapshot: Bool? = nil) {
        self.id = id; self.rev = rev; self.html = html; self.snapshot = snapshot
    }
}

public enum BoardDocumentError: Error, Equatable, Sendable {
    case malformed, tooLarge, tooManyElements, tooManyScreens, screenTooLarge
}

/// The whole board as the web stores it in `room_excalidraw_boards.document`.
public struct BoardDocument: Equatable, Sendable {
    public static let maxBytes = 4_000_000
    public static let maxElements = 5000
    public static let maxScreens = 200
    public static let maxScreenHTML = 200_000

    public var elements: [BoardElement]
    public var screens: [BoardScreen]

    public init(elements: [BoardElement] = [], screens: [BoardScreen] = []) {
        self.elements = elements
        self.screens = screens
    }

    private struct Wire: Codable {
        let version: Int
        let elements: [BoardElement]
        let screens: [BoardScreen]
    }

    static func isValidScreenID(_ id: String) -> Bool {
        id.range(of: #"^[a-z][a-z0-9_-]{0,63}$"#, options: .regularExpression) != nil
    }

    public static func decode(_ data: Data) throws(BoardDocumentError) -> BoardDocument {
        guard data.count <= maxBytes, let wire = try? JSONDecoder().decode(Wire.self, from: data), wire.version == 1 else {
            throw .malformed
        }
        return try validated(elements: wire.elements, screens: wire.screens)
    }

    static func validated(elements: [BoardElement], screens: [BoardScreen]) throws(BoardDocumentError) -> BoardDocument {
        guard elements.count <= maxElements, screens.count <= maxScreens,
              screens.allSatisfy({ isValidScreenID($0.id) && $0.rev >= 1 && $0.html.utf16.count <= maxScreenHTML }) else {
            throw .malformed
        }
        return BoardDocument(elements: elements, screens: screens)
    }

    /// The JSON the web's save accepts. Deleted elements are left out, as the web does.
    public func encoded() throws(BoardDocumentError) -> Data {
        let live = elements.filter { !$0.isDeleted }
        guard live.count <= Self.maxElements else { throw .tooManyElements }
        guard screens.count <= Self.maxScreens else { throw .tooManyScreens }
        guard screens.allSatisfy({ $0.html.utf16.count <= Self.maxScreenHTML }) else { throw .screenTooLarge }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(Wire(version: 1, elements: live, screens: screens)) else { throw .malformed }
        guard data.count <= Self.maxBytes else { throw .tooLarge }
        return data
    }

    public func element(id: String) -> BoardElement? { elements.first { $0.id == id } }
    public func index(of id: String) -> Int? { elements.firstIndex { $0.id == id } }
}
