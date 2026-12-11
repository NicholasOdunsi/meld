import AppKit
import OrionAppCore
import SwiftUI

/// Draws a board into a SwiftUI Canvas. Elements are drawn in scene space; selection chrome in view space.
struct BoardRenderer {
    let camera: BoardCamera
    let dark: Bool
    /// A sleeping screen's picture, asked for by the screen's id and its frame's size on the board.
    let screenPicture: (String, CGSize) -> SleepingScreen
    let libraryImage: (String) -> NSImage?
    let textColor: Color
    let gridColor: Color
    let selectionColor: Color
    /// A screen frame's short name for the label row, by the screen's id. Nil when it has none.
    var screenName: (String) -> String? = { _ in nil }

    func draw(_ elements: [BoardElement], selection: Set<String>, marquee: CGRect?, editingTextID: String?,
              in context: inout GraphicsContext, size: CGSize) {
        drawGrid(in: &context, size: size)
        let visible = camera.visibleSceneRect(viewSize: size).insetBy(dx: -64, dy: -64)
        var scene = context
        scene.scaleBy(x: camera.zoom, y: camera.zoom)
        scene.translateBy(x: camera.scrollX, y: camera.scrollY)
        for element in elements where !element.isDeleted && element.id != editingTextID
            && BoardGeometry.bounds(of: element).intersects(visible) {
            draw(element, in: scene)
        }
        drawSelection(elements.filter { selection.contains($0.id) }, in: &context)
        if let marquee {
            let rect = camera.toView(marquee.standardized)
            context.fill(Path(rect), with: .color(selectionColor.opacity(0.08)))
            context.stroke(Path(rect), with: .color(selectionColor), lineWidth: 1)
        }
    }

    // MARK: Elements

    private func draw(_ element: BoardElement, in parent: GraphicsContext) {
        var context = parent
        context.opacity = element.opacity / 100
        let box = BoardGeometry.box(of: element)
        if element.angle != 0 {
            context.translateBy(x: box.midX, y: box.midY)
            context.rotate(by: .radians(element.angle))
            context.translateBy(x: -box.midX, y: -box.midY)
        }
        let stroke = colour(element.strokeColor)
        let fill = colour(element.backgroundColor)
        let style = strokeStyle(for: element)
        switch element.kind {
        case .rectangle:
            let radius = BoardCorners.drawnRadius(of: element, in: box)
            let path = Path(roundedRect: box, cornerRadius: radius)
            if let fill { context.fill(path, with: .color(fill)) }
            if let stroke { context.stroke(path, with: .color(stroke), style: style) }
        case .ellipse:
            let path = Path(ellipseIn: box)
            if let fill { context.fill(path, with: .color(fill)) }
            if let stroke { context.stroke(path, with: .color(stroke), style: style) }
        case .diamond:
            var path = Path()
            path.addLines([CGPoint(x: box.midX, y: box.minY), CGPoint(x: box.maxX, y: box.midY),
                           CGPoint(x: box.midX, y: box.maxY), CGPoint(x: box.minX, y: box.midY)])
            path.closeSubpath()
            if let fill { context.fill(path, with: .color(fill)) }
            if let stroke { context.stroke(path, with: .color(stroke), style: style) }
        case .line, .arrow:
            drawLinear(element, stroke: stroke, fill: fill, style: style, in: context)
        case .freedraw:
            drawFreedraw(element, stroke: stroke, in: context)
        case .text:
            drawText(element, colour: stroke ?? textColor, in: context)
        case .image:
            drawImage(element.customData?["orionLibraryItemId"]?.stringValue.flatMap(libraryImage), in: box, context: context)
        case .embeddable:
            let screen = BoardFactory.screenID(fromLink: element.link).map { screenPicture($0, box.size) }
            drawSleepingScreen(screen ?? .unavailable, in: box, context: context)
            drawScreenName(of: element, box: box, in: context)
        case .frame:
            drawFrame(element, box: box, in: context)
        case .other:
            context.stroke(Path(box), with: .color(gridColor), style: StrokeStyle(lineWidth: 1 / camera.zoom, dash: [6 / camera.zoom]))
        }
    }

    private func drawLinear(_ element: BoardElement, stroke: Color?, fill: Color?, style: StrokeStyle, in context: GraphicsContext) {
        let points = element.points.map { CGPoint(x: element.x + $0.x, y: element.y + $0.y) }
        guard points.count >= 2 else { return }
        var path = Path()
        path.addLines(points)
        if BoardGeometry.isClosedLine(element), let fill {
            var shape = path
            shape.closeSubpath()
            context.fill(shape, with: .color(fill))
        }
        guard let stroke else { return }
        context.stroke(path, with: .color(stroke), style: style)
        let head = max(10, element.strokeWidth * 4)
        if element["endArrowhead"]?.stringValue != nil, let last = points.last {
            context.stroke(arrowhead(at: last, from: points[points.count - 2], length: head), with: .color(stroke), style: StrokeStyle(lineWidth: element.strokeWidth, lineCap: .round, lineJoin: .round))
        }
        if element["startArrowhead"]?.stringValue != nil, let first = points.first {
            context.stroke(arrowhead(at: first, from: points[1], length: head), with: .color(stroke), style: StrokeStyle(lineWidth: element.strokeWidth, lineCap: .round, lineJoin: .round))
        }
    }

    private func arrowhead(at tip: CGPoint, from previous: CGPoint, length: Double) -> Path {
        let angle = atan2(Double(tip.y - previous.y), Double(tip.x - previous.x))
        let spread = Double.pi / 7
        var path = Path()
        path.move(to: CGPoint(x: tip.x - length * cos(angle - spread), y: tip.y - length * sin(angle - spread)))
        path.addLine(to: tip)
        path.addLine(to: CGPoint(x: tip.x - length * cos(angle + spread), y: tip.y - length * sin(angle + spread)))
        return path
    }

    private func drawFreedraw(_ element: BoardElement, stroke: Color?, in context: GraphicsContext) {
        guard let stroke else { return }
        let points = element.points.map { CGPoint(x: element.x + $0.x, y: element.y + $0.y) }
        guard let first = points.first else { return }
        var path = Path()
        path.move(to: first)
        // Smooth through midpoints so a fast stroke doesn't look jagged.
        for index in 1..<max(points.count, 1) {
            let mid = CGPoint(x: (points[index - 1].x + points[index].x) / 2, y: (points[index - 1].y + points[index].y) / 2)
            path.addQuadCurve(to: mid, control: points[index - 1])
        }
        if let last = points.last { path.addLine(to: last) }
        context.stroke(path, with: .color(stroke), style: StrokeStyle(lineWidth: element.strokeWidth * 2, lineCap: .round, lineJoin: .round))
    }

    private func drawText(_ element: BoardElement, colour: Color, in context: GraphicsContext) {
        let lineHeight = element.fontSize * element.lineHeight
        let font = BoardTextLayout.swiftUIFont(size: element.fontSize, family: element.fontFamily)
        let lines = element.text.components(separatedBy: "\n")
        let total = Double(lines.count) * lineHeight
        let top: Double = switch element.verticalAlign {
        case "middle": element.y + (element.height - total) / 2
        case "bottom": element.y + element.height - total
        default: element.y
        }
        for (index, line) in lines.enumerated() {
            let y = top + Double(index) * lineHeight
            let (x, anchor): (Double, UnitPoint) = switch element.textAlign {
            case "center": (element.x + element.width / 2, .top)
            case "right": (element.x + element.width, .topTrailing)
            default: (element.x, .topLeading)
            }
            context.draw(Text(line).font(font).foregroundStyle(colour), at: CGPoint(x: x, y: y), anchor: anchor)
        }
    }

    private func drawImage(_ image: NSImage?, in box: CGRect, context: GraphicsContext) {
        guard let image else {
            context.fill(Path(box), with: .color(gridColor.opacity(0.35)))
            context.stroke(Path(box), with: .color(gridColor), lineWidth: 1 / camera.zoom)
            return
        }
        drawPicture(image, in: box, context: context)
    }

    /// A sleeping screen is its picture at every zoom (scaled to fit), or a quiet box while the picture is made.
    private func drawSleepingScreen(_ screen: SleepingScreen, in box: CGRect, context: GraphicsContext) {
        let look = SleepingFramePlan.look(phase: screen.phase, onScreenWidth: box.width * camera.zoom)
        if look == .picture, let image = screen.image {
            drawPicture(image, in: box, context: context)
            return
        }
        let radius = 6 / camera.zoom
        let shape = Path(roundedRect: box, cornerRadius: radius)
        context.fill(shape, with: .color(gridColor.opacity(0.18)))
        context.stroke(shape, with: .color(gridColor.opacity(0.8)), lineWidth: 1 / camera.zoom)
        guard case .placeholder(let caption?) = look else { return }
        let text = Text(caption).font(.system(size: 13 / camera.zoom)).foregroundStyle(textColor.opacity(0.45))
        context.draw(text, at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
    }

    private func drawPicture(_ image: NSImage, in box: CGRect, context: GraphicsContext) {
        var clipped = context
        clipped.clip(to: Path(box))
        let size = image.size
        let scale = max(box.width / max(size.width, 1), box.height / max(size.height, 1))
        let drawn = CGRect(x: box.minX, y: box.minY, width: size.width * scale, height: size.height * scale)
        clipped.draw(Image(nsImage: image).interpolation(.high), in: drawn)
        context.stroke(Path(box), with: .color(gridColor), lineWidth: 1 / camera.zoom)
    }

    private func drawFrame(_ element: BoardElement, box: CGRect, in context: GraphicsContext) {
        let border = element.strokeColor == "#bbb" ? gridColor : (colour(element.strokeColor) ?? gridColor)
        context.stroke(Path(roundedRect: box, cornerRadius: 8 / camera.zoom), with: .color(border), lineWidth: 1.5 / camera.zoom)
        guard let name = element.name, !name.isEmpty else { return }
        drawLabel(name, above: box, in: context)
    }

    /// A screen's name sits on the label row above its top-left corner, so the play button above the
    /// top-right corner has the row to itself. The name shortens to leave that room, and hides when none is left.
    private func drawScreenName(of element: BoardElement, box: CGRect, in context: GraphicsContext) {
        let screenID = BoardFactory.screenID(fromLink: element.link)
        let name = element.name ?? screenID.flatMap(screenName)
        guard let name, let text = ScreenLabel.text(name, onScreenWidth: box.width * camera.zoom) else { return }
        drawLabel(text, above: box, in: context)
    }

    private func drawLabel(_ text: String, above box: CGRect, in context: GraphicsContext) {
        let label = Text(text).font(.system(size: 12 / camera.zoom, weight: .semibold)).foregroundStyle(textColor.opacity(0.7))
        context.draw(label, at: CGPoint(x: box.minX, y: box.minY - 6 / camera.zoom), anchor: .bottomLeading)
    }

    // MARK: Chrome

    private func drawGrid(in context: inout GraphicsContext, size: CGSize) {
        let step = (camera.zoom >= 0.4 ? 24.0 : 120.0) * camera.zoom
        guard step >= 6 else { return }
        let origin = camera.toView(CGPoint.zero)
        var y = origin.y.truncatingRemainder(dividingBy: step)
        while y < size.height {
            var x = origin.x.truncatingRemainder(dividingBy: step)
            while x < size.width {
                context.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(gridColor.opacity(0.5)))
                x += step
            }
            y += step
        }
    }

    private func drawSelection(_ selected: [BoardElement], in context: inout GraphicsContext) {
        guard !selected.isEmpty else { return }
        for element in selected {
            context.stroke(Path(camera.toView(BoardGeometry.bounds(of: element)).insetBy(dx: -4, dy: -4)),
                           with: .color(selectionColor), lineWidth: 1)
        }
        guard selected.count == 1, let only = selected.first, only.angle == 0 else { return }
        let box = camera.toView(BoardGeometry.box(of: only)).insetBy(dx: -4, dy: -4)
        for handle in BoardHandle.allCases.map({ BoardHandles.position($0, of: box) }) {
            let square = CGRect(x: handle.x - 4, y: handle.y - 4, width: 8, height: 8)
            context.fill(Path(square), with: .color(.white))
            context.stroke(Path(square), with: .color(selectionColor), lineWidth: 1)
        }
    }

    // MARK: Style

    private func colour(_ text: String) -> Color? {
        guard let rgba = BoardColor.parse(text) else { return nil }
        let adapted = BoardColor.adapted(rgba, dark: dark)
        return Color(.sRGB, red: adapted.r, green: adapted.g, blue: adapted.b, opacity: adapted.a)
    }

    private func strokeStyle(for element: BoardElement) -> StrokeStyle {
        let width = element.strokeWidth
        return switch element.strokeStyle {
        case "dashed": StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: [8, 8 + width])
        case "dotted": StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: [1.5, 6 + width])
        default: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        }
    }
}
