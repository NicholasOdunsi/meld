/// The dock's tools, in dock order. Shortcuts match the web Canvas.
public enum BoardTool: String, CaseIterable, Sendable {
    case select, hand, frame, pen, rectangle, ellipse, triangle, diamond, line, arrow, text, image, eraser

    public var label: String {
        switch self {
        case .select: "Select"
        case .hand: "Hand"
        case .frame: "Frame"
        case .pen: "Pen"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        case .triangle: "Triangle"
        case .diamond: "Diamond"
        case .line: "Line"
        case .arrow: "Arrow"
        case .text: "Text"
        case .image: "Image"
        case .eraser: "Eraser"
        }
    }

    public var shortcut: String {
        switch self {
        case .select: "V"
        case .hand: "H"
        case .frame: "F"
        case .pen: "P"
        case .rectangle: "R"
        case .ellipse: "O"
        case .triangle: "Y"
        case .diamond: "D"
        case .line: "L"
        case .arrow: "A"
        case .text: "T"
        case .image: "9"
        case .eraser: "E"
        }
    }

    public static let shapeTools: [BoardTool] = [.rectangle, .ellipse, .triangle, .diamond, .line, .arrow]
    public var isShape: Bool { Self.shapeTools.contains(self) }

    public static func forShortcut(_ key: String) -> BoardTool? {
        allCases.first { $0.shortcut == key.uppercased() }
    }
}
