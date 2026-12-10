/// The style new elements get; the shape panel edits it alongside the selection.
public struct BoardStyle: Equatable, Sendable {
    public var strokeColor = "#1e1e1e"
    public var backgroundColor = "transparent"
    public var strokeWidth = 2.0
    public var strokeStyle = "solid"
    public var opacity = 100.0
    public var rounded = true
    /// The radius new rectangles get when `rounded`.
    public var cornerRadius = BoardCorners.defaultRadius
    public var fontSize = 20.0
    /// Excalidraw's font family number. See `BoardFont`.
    public var fontFamily = 5
    /// "left", "center" or "right".
    public var textAlign = "left"
    public init() {}
}

/// The font families the text panel offers: ones the board stores, the website draws (Excalidraw 0.18),
/// and the Mac draws as the matching look (`BoardTextLayout`: system sans, or monospaced for 3 and 8).
/// Excalidraw's hand-drawn families (Virgil, Excalifont) are left out because the Mac can't draw them.
public enum BoardFont: Int, CaseIterable, Sendable {
    /// Excalidraw's Helvetica.
    case sans = 2
    /// Excalidraw's Cascadia.
    case mono = 3

    public var name: String {
        switch self {
        case .sans: "Sans"
        case .mono: "Mono"
        }
    }
}

public enum BoardStyleChange: Equatable, Sendable {
    /// nil means no fill ("transparent").
    case fill(String?)
    case stroke(String)
    /// Clamped to 1...8.
    case strokeWidth(Double)
    /// "solid", "dashed" or "dotted".
    case strokeStyle(String)
    case rounded(Bool)
    /// Clamped to 0...200. 0 is square. Rectangles only.
    case cornerRadius(Double)
    /// Clamped to 0...100.
    case opacity(Double)
    /// Clamped to 8...200. Text only.
    case fontSize(Double)
    /// One of `BoardFont`. Text only.
    case fontFamily(Int)
    /// "left", "center" or "right". Text only.
    case textAlign(String)
}

/// Which shape-panel controls do something for an element (port of the web's applicableControls).
public struct BoardControls: Equatable, Sendable {
    public var panel, fill, stroke, thickness, style, corners, opacity, fontSize: Bool

    public init(panel: Bool, fill: Bool, stroke: Bool, thickness: Bool, style: Bool, corners: Bool, opacity: Bool, fontSize: Bool) {
        self.panel = panel; self.fill = fill; self.stroke = stroke; self.thickness = thickness
        self.style = style; self.corners = corners; self.opacity = opacity; self.fontSize = fontSize
    }

    static let none = BoardControls(panel: false, fill: false, stroke: false, thickness: false, style: false, corners: false, opacity: false, fontSize: false)
    static let lineLike = BoardControls(panel: true, fill: false, stroke: true, thickness: true, style: true, corners: false, opacity: true, fontSize: false)

    public static func applicable(to element: BoardElement) -> BoardControls {
        var controls = lineLike
        switch element.kind {
        case .rectangle: controls.fill = true; controls.corners = true
        case .ellipse, .diamond, .freedraw: controls.fill = true
        case .line: controls.fill = BoardGeometry.isClosedLine(element)
        case .arrow: break
        case .text: return BoardControls(panel: true, fill: false, stroke: true, thickness: false, style: false, corners: false, opacity: true, fontSize: true)
        default: return none
        }
        return controls
    }
}
