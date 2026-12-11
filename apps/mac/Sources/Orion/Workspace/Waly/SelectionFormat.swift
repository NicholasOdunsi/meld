import Foundation

/// Only unambiguous selection commands are handled locally. Requests for a
/// specific phrase, a block, or a rewrite go through the document writer.
enum SelectionFormat: Equatable {
    case mark(String)
    case color(String)

    var command: [String: String] {
        switch self {
        case .mark(let mark): ["mark": mark]
        case .color(let hex): ["mark": "textStyle", "color": hex]
        }
    }

    init?(_ spoken: String) {
        let words = spoken.lowercased().split { !$0.isLetter }.map(String.init)
        let fillers: Set<String> = ["please", "make", "change", "set", "the", "this", "it", "that",
                                    "selected", "selection", "text", "color", "colour", "to", "in",
                                    "my", "of", "font", "apply", "turn"]
        let actions = words.filter { !fillers.contains($0) }
        guard actions.count == 1 else { return nil }
        switch actions[0] {
        case "bold", "underline", "highlight", "italic": self = .mark(actions[0])
        case "italicize", "italics": self = .mark("italic")
        case "strikethrough": self = .mark("strike")
        default:
            let colors = ["red": "#dc2626", "blue": "#2563eb", "green": "#16a34a",
                          "orange": "#ea580c", "purple": "#9333ea", "pink": "#db2777",
                          "yellow": "#eab308", "gray": "#737373", "grey": "#737373",
                          "black": "#000000", "white": "#ffffff", "teal": "#0d9488"]
            guard let hex = colors[actions[0]] else { return nil }
            self = .color(hex)
        }
    }
}
