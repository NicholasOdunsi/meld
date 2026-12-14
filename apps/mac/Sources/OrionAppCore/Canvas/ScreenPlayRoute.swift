import CoreGraphics
import Foundation

/// Where a playing screen has got to after its buttons were followed: the screen it shows now and the
/// ones before it. Screens are board screen ids ("ds-<id>" for design screens).
public struct ScreenPlayRoute: Equatable, Sendable {
    /// The most screens ‹ can go back through. Older ones are forgotten.
    public static let maxBack = 50
    public static let deadLinkMessage = "That button doesn't lead anywhere yet"

    /// The element's own screen, where play started.
    public let home: String
    public private(set) var current: String
    public private(set) var backStack: [String] = []

    public init(home: String) {
        self.home = home
        current = home
    }

    public var canGoBack: Bool { !backStack.isEmpty }

    /// Moves on to `screen`, remembering the one shown now.
    public mutating func go(to screen: String) {
        guard screen != current else { return }
        backStack.append(current)
        if backStack.count > Self.maxBack { backStack.removeFirst(backStack.count - Self.maxBack) }
        current = screen
    }

    /// Goes back one screen and returns it, or nil when there's nowhere to go back to.
    @discardableResult
    public mutating func goBack() -> String? {
        guard let previous = backStack.popLast() else { return nil }
        current = previous
        return previous
    }

    /// `data-meld-action` values in markup, in the order they appear. A value that isn't a screen key is left out.
    public static func actionKeys(in html: String) -> [String] {
        var keys: [String] = []
        var search = html.startIndex
        let marker = "data-meld-action"
        while let found = html.range(of: marker, range: search..<html.endIndex) {
            var index = found.upperBound
            while index < html.endIndex, html[index].isWhitespace { index = html.index(after: index) }
            guard index < html.endIndex, html[index] == "=" else {
                search = found.upperBound
                continue
            }
            index = html.index(after: index)
            while index < html.endIndex, html[index].isWhitespace { index = html.index(after: index) }
            guard index < html.endIndex else { break }
            let quote = html[index]
            let key: Substring
            if quote == "\"" || quote == "'" {
                let start = html.index(after: index)
                guard let end = html[start...].firstIndex(of: quote) else { break }
                key = html[start..<end]
                search = html.index(after: end)
            } else {
                let start = index
                while index < html.endIndex, html[index] != ">", !html[index].isWhitespace {
                    index = html.index(after: index)
                }
                key = html[start..<index]
                search = index
            }
            let text = String(key)
            if BoardDocument.isValidScreenID(text) { keys.append(text) }
        }
        return keys
    }

    /// The built design screen a button's key points at.
    public static func target(forKey key: String, among screens: [StreamScreen]) -> StreamScreen? {
        screens.first { $0.state == .built && $0.screenKey == key }
    }

    /// A design screen's id on the board.
    public static func boardScreenID(for screen: StreamScreen) -> String {
        "ds-" + screen.id.lowercased()
    }

    /// The page's own size when its shape doesn't match the box, so it sits letterboxed inside it.
    /// Nil when the shapes match (within 1%) and the page can simply fill the box.
    public static func pageSize(content: CGSize, box: CGSize) -> CGSize? {
        guard content.width > 0, content.height > 0, box.width > 0, box.height > 0 else { return nil }
        let page = content.width / content.height
        let frame = box.width / box.height
        return abs(page - frame) / frame < 0.01 ? nil : content
    }

    /// `content` scaled to fit inside `box`, centred.
    public static func letterbox(_ content: CGSize, in box: CGRect) -> CGRect {
        guard content.width > 0, content.height > 0, box.width > 0, box.height > 0 else { return box }
        let scale = min(box.width / content.width, box.height / content.height)
        let size = CGSize(width: content.width * scale, height: content.height * scale)
        return CGRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height)
    }
}
