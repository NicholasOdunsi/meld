import CoreGraphics
import Foundation

/// New elements with every field Excalidraw expects, so the web opens them as its own.
public enum BoardFactory {
    public static let defaultSize = 120.0
    public static let screenLinkPrefix = "orion-screen://"
    public static let flowLinkPrefix = "orion-flow://"

    public static func shape(_ kind: BoardElementKind, rect: CGRect, style: BoardStyle, ids: BoardIDs) -> BoardElement {
        var fields = base(rect: rect, style: style, ids: ids)
        if style.rounded {
            if kind == .rectangle, let roundness = BoardCorners.roundness(forRadius: style.cornerRadius) { fields["roundness"] = roundness }
            if kind == .diamond { fields["roundness"] = .object(["type": .int(2)]) }
        }
        return BoardElement(id: ids.makeID(), type: kind.rawValue, fields: fields)
    }

    /// Orion's triangle: a closed line whose first point is its bottom-left corner.
    public static func triangle(rect: CGRect, style: BoardStyle, ids: BoardIDs) -> BoardElement {
        let r = rect.standardized
        var fields = base(rect: r, style: style, ids: ids)
        fields["y"] = .numeric(r.maxY)
        fields["points"] = points([CGPoint(x: 0, y: 0), CGPoint(x: r.width / 2, y: -r.height), CGPoint(x: r.width, y: 0), CGPoint(x: 0, y: 0)])
        fields.merge(linearExtras(arrow: false)) { _, new in new }
        fields["polygon"] = .bool(true)
        return BoardElement(id: ids.makeID(), type: "line", fields: fields)
    }

    public static func linear(_ kind: BoardElementKind, from: CGPoint, to: CGPoint, style: BoardStyle, ids: BoardIDs) -> BoardElement {
        var fields = base(rect: CGRect(x: from.x, y: from.y, width: 0, height: 0), style: style, ids: ids)
        fields["width"] = .numeric(abs(Double(to.x - from.x)))
        fields["height"] = .numeric(abs(Double(to.y - from.y)))
        fields["points"] = points([.zero, CGPoint(x: to.x - from.x, y: to.y - from.y)])
        fields.merge(linearExtras(arrow: kind == .arrow)) { _, new in new }
        return BoardElement(id: ids.makeID(), type: kind == .arrow ? "arrow" : "line", fields: fields)
    }

    public static func freedraw(points scenePoints: [CGPoint], style: BoardStyle, ids: BoardIDs) -> BoardElement {
        let origin = scenePoints.first ?? .zero
        let relative = scenePoints.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) }
        var fields = base(rect: CGRect(origin: origin, size: .zero), style: style, ids: ids)
        let xs = relative.map { Double($0.x) }, ys = relative.map { Double($0.y) }
        fields["width"] = .numeric((xs.max() ?? 0) - (xs.min() ?? 0))
        fields["height"] = .numeric((ys.max() ?? 0) - (ys.min() ?? 0))
        fields["points"] = points(relative)
        fields["pressures"] = .array([])
        fields["simulatePressure"] = .bool(true)
        fields["lastCommittedPoint"] = .null
        return BoardElement(id: ids.makeID(), type: "freedraw", fields: fields)
    }

    public static func text(_ string: String, at origin: CGPoint, size: CGSize, style: BoardStyle, ids: BoardIDs) -> BoardElement {
        var textStyle = style
        textStyle.backgroundColor = "transparent"
        var fields = base(rect: CGRect(origin: origin, size: size), style: textStyle, ids: ids)
        fields["text"] = .string(string)
        fields["originalText"] = .string(string)
        fields["fontSize"] = .numeric(style.fontSize)
        fields["fontFamily"] = .int(style.fontFamily)
        fields["textAlign"] = .string(style.textAlign)
        fields["verticalAlign"] = .string("top")
        fields["containerId"] = .null
        fields["autoResize"] = .bool(true)
        fields["lineHeight"] = .number(1.25)
        return BoardElement(id: ids.makeID(), type: "text", fields: fields)
    }

    public static func frame(rect: CGRect, name: String, ids: BoardIDs) -> BoardElement {
        var style = BoardStyle()
        style.strokeColor = "#bbb"
        var fields = base(rect: rect, style: style, ids: ids)
        fields["name"] = .string(name)
        return BoardElement(id: ids.makeID(), type: "frame", fields: fields)
    }

    /// A picture saved in the Inspiration library. The web sees an image whose file it doesn't have.
    public static func image(libraryItemID: UUID, rect: CGRect, ids: BoardIDs) -> BoardElement {
        let id = libraryItemID.uuidString.lowercased()
        var fields = base(rect: rect, style: BoardStyle(), ids: ids)
        fields["fileId"] = .string(id)
        fields["status"] = .string("saved")
        fields["scale"] = .array([.int(1), .int(1)])
        fields["crop"] = .null
        fields["customData"] = .object(["orionLibraryItemId": .string(id)])
        return BoardElement(id: ids.makeID(), type: "image", fields: fields)
    }

    public static func screenFrame(screenID: String, rect: CGRect, ids: BoardIDs) -> BoardElement {
        var style = BoardStyle()
        style.strokeColor = "transparent"
        var fields = base(rect: rect, style: style, ids: ids)
        fields["link"] = .string(screenLinkPrefix + screenID)
        return BoardElement(id: "frame-\(ids.makeID())", type: "embeddable", fields: fields)
    }

    public static func screenID(fromLink link: String?) -> String? {
        guard let link, link.hasPrefix(screenLinkPrefix) else { return nil }
        let id = String(link.dropFirst(screenLinkPrefix.count))
        return BoardDocument.isValidScreenID(id) ? id : nil
    }

    /// A folded flow card. `rect` is the start screen's size, kept as the card's folded size.
    public static func flowCard(flowID: String, rect: CGRect, ids: BoardIDs) -> BoardElement {
        var style = BoardStyle()
        style.strokeColor = "transparent"
        let r = rect.standardized
        var fields = base(rect: r, style: style, ids: ids)
        fields["link"] = .string(flowLinkPrefix + flowID.lowercased())
        fields["customData"] = .object([
            FlowCardState.expandedKey: .bool(false),
            FlowCardState.openSidesKey: .array([]),
            FlowCardState.shownKey: .null,
            FlowCardState.foldedWidthKey: .numeric(Double(r.width)),
            FlowCardState.foldedHeightKey: .numeric(Double(r.height)),
        ])
        return BoardElement(id: "flow-\(ids.makeID())", type: "embeddable", fields: fields)
    }

    /// The flow a card stands for: a valid uuid, lowercased.
    public static func flowID(fromLink link: String?) -> String? {
        guard let link, link.hasPrefix(flowLinkPrefix),
              let uuid = UUID(uuidString: String(link.dropFirst(flowLinkPrefix.count))) else { return nil }
        return uuid.uuidString.lowercased()
    }

    // MARK: Pieces

    static func base(rect: CGRect, style: BoardStyle, ids: BoardIDs) -> [String: BoardValue] {
        let r = rect.standardized
        return [
            "x": .numeric(Double(r.minX)), "y": .numeric(Double(r.minY)),
            "width": .numeric(Double(r.width)), "height": .numeric(Double(r.height)),
            "angle": .int(0), "strokeColor": .string(style.strokeColor), "backgroundColor": .string(style.backgroundColor),
            "fillStyle": .string("solid"), "strokeWidth": .numeric(style.strokeWidth), "strokeStyle": .string(style.strokeStyle),
            "roughness": .int(0), "opacity": .numeric(style.opacity), "groupIds": .array([]), "frameId": .null,
            "roundness": .null, "seed": .int(ids.makeNonce()), "version": .int(1), "versionNonce": .int(ids.makeNonce()),
            "isDeleted": .bool(false), "boundElements": .null, "updated": .numeric(ids.nowMilliseconds()),
            "link": .null, "locked": .bool(false),
        ]
    }

    static func points(_ list: [CGPoint]) -> BoardValue {
        .array(list.map { .array([.numeric(Double($0.x)), .numeric(Double($0.y))]) })
    }

    static func linearExtras(arrow: Bool) -> [String: BoardValue] {
        var extras: [String: BoardValue] = [
            "lastCommittedPoint": .null, "startBinding": .null, "endBinding": .null,
            "startArrowhead": .null, "endArrowhead": arrow ? .string("arrow") : .null,
        ]
        if arrow { extras["elbowed"] = .bool(false) }
        return extras
    }
}
