import AppKit
import OrionAppCore

extension BoardInteraction {
    /// Under this many screen points a press counts as a click.
    static let clickSlop = 6.0

    func createDown(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let scene = store.camera.toScene(point)
        let ids = store.ids
        let style = store.style
        switch store.tool {
        case .text:
            beginText(at: scene)
        case .eraser:
            store.beginChange()
            drag = .erasing(erased: [])
            eraseAt(scene)
        case .pen:
            let element = BoardFactory.freedraw(points: [scene], style: style, ids: ids)
            store.beginChange()
            store.applyLive { $0.append(element) }
            drag = .drawing(id: element.id, points: [scene])
        default:
            guard let element = newElement(tool: store.tool, rect: CGRect(origin: scene, size: .zero), from: scene, to: scene) else { return }
            store.beginChange()
            store.applyLive { $0.append(element) }
            drag = .creating(id: element.id, start: scene, tool: store.tool)
        }
    }

    func createDragged(to point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let scene = store.camera.toScene(point)
        switch drag {
        case .creating(let id, let start, let tool):
            var end = scene
            if modifiers.contains(.shift), tool != .line, tool != .arrow {
                let side = max(abs(scene.x - start.x), abs(scene.y - start.y))
                end = CGPoint(x: start.x + (scene.x >= start.x ? side : -side), y: start.y + (scene.y >= start.y ? side : -side))
            }
            replace(id, tool: tool, from: start, to: end)
        case .drawing(let id, var points):
            points.append(scene)
            let ids = store.ids
            let style = store.style
            store.applyLive { elements in
                guard let index = elements.firstIndex(where: { $0.id == id }) else { return }
                elements[index] = BoardFactory.freedraw(points: points, style: style, ids: ids).copy(id: id)
            }
            drag = .drawing(id: id, points: points)
        case .erasing:
            eraseAt(scene)
        default:
            break
        }
    }

    func createUp(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let scene = store.camera.toScene(point)
        switch drag {
        case .creating(let id, let start, let tool):
            let travelled = hypot(scene.x - start.x, scene.y - start.y) * store.camera.zoom
            if travelled < Self.clickSlop {
                if tool == .line || tool == .arrow {
                    store.cancelChange()
                    drag = .none
                    return
                }
                let size = tool == .frame ? CGSize(width: 480, height: 640) : CGSize(width: BoardFactory.defaultSize, height: BoardFactory.defaultSize)
                let origin = CGPoint(x: start.x - size.width / 2, y: start.y - size.height / 2)
                replace(id, tool: tool, from: origin, to: CGPoint(x: origin.x + size.width, y: origin.y + size.height))
            }
            let ids = store.ids
            store.applyLive { BoardEditing.assignFrames([id], in: &$0, ids: ids) }
            store.endChange()
            store.select([id])
            store.tool = .select
        case .drawing(let id, _):
            let ids = store.ids
            store.applyLive { BoardEditing.assignFrames([id], in: &$0, ids: ids) }
            store.endChange()
        case .erasing:
            store.endChange(explicitDelete: true)
        default:
            break
        }
        drag = .none
    }

    // MARK: Text

    func beginText(at scene: CGPoint) {
        let element = BoardFactory.text("", at: scene, size: CGSize(width: 1, height: store.style.fontSize * 1.25),
                                        style: store.style, ids: store.ids)
        store.beginChange()
        store.applyLive { $0.append(element) }
        store.select([element.id])
        store.editingTextID = element.id
        store.tool = .select
        // A drag from here sets where the text lands. Its box stays the size of the text, never the dragged rectangle.
        drag = .creating(id: element.id, start: scene, tool: .text)
    }

    /// Puts a text box with the dragged rectangle's top-left corner, sized to the text itself.
    func placeText(_ id: String, from start: CGPoint, to scene: CGPoint) {
        let origin = CGPoint(x: min(start.x, scene.x), y: min(start.y, scene.y))
        store.applyLive { elements in
            guard let index = elements.firstIndex(where: { $0.id == id }) else { return }
            var element = elements[index]
            let size = BoardTextLayout.size(of: element)
            element.x = Double(origin.x)
            element.y = Double(origin.y)
            element.width = size.width
            element.height = size.height
            elements[index] = element
        }
    }

    /// Grows the box with the letters while they are still being typed. One undo step, recorded on commit.
    func updateLiveText(_ text: String) {
        guard let id = store.editingTextID else { return }
        store.beginChange()
        store.applyLive { elements in
            guard let index = elements.firstIndex(where: { $0.id == id }) else { return }
            var element = elements[index]
            element.text = text
            let size = BoardTextLayout.size(of: text, fontSize: element.fontSize, family: element.fontFamily, lineHeight: element.lineHeight)
            element.width = size.width
            element.height = size.height
            elements[index] = element
        }
    }

    /// Ends text editing. Empty text is removed.
    func commitText(_ text: String) {
        guard let id = store.editingTextID else { return }
        store.editingTextID = nil
        store.beginChange()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let ids = store.ids
        store.applyLive { elements in
            guard let index = elements.firstIndex(where: { $0.id == id }) else { return }
            if trimmed.isEmpty {
                elements.remove(at: index)
                return
            }
            var element = elements[index]
            element.text = text
            let size = BoardTextLayout.size(of: text, fontSize: element.fontSize, family: element.fontFamily, lineHeight: element.lineHeight)
            element.width = size.width
            element.height = size.height
            element.touch(nowMilliseconds: ids.nowMilliseconds(), nonce: ids.makeNonce())
            elements[index] = element
            BoardEditing.assignFrames([id], in: &elements, ids: ids)
        }
        store.endChange()
        if trimmed.isEmpty { store.select([]) }
    }

    // MARK: Helpers

    private func newElement(tool: BoardTool, rect: CGRect, from: CGPoint, to: CGPoint) -> BoardElement? {
        let ids = store.ids, style = store.style
        return switch tool {
        case .rectangle: BoardFactory.shape(.rectangle, rect: rect, style: style, ids: ids)
        case .ellipse: BoardFactory.shape(.ellipse, rect: rect, style: style, ids: ids)
        case .diamond: BoardFactory.shape(.diamond, rect: rect, style: style, ids: ids)
        case .triangle: BoardFactory.triangle(rect: rect, style: style, ids: ids)
        case .frame: BoardFactory.frame(rect: rect, name: "Frame", ids: ids)
        case .line: BoardFactory.linear(.line, from: from, to: to, style: style, ids: ids)
        case .arrow: BoardFactory.linear(.arrow, from: from, to: to, style: style, ids: ids)
        default: nil
        }
    }

    private func replace(_ id: String, tool: BoardTool, from start: CGPoint, to end: CGPoint) {
        let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
        guard let fresh = newElement(tool: tool, rect: rect, from: start, to: end)?.copy(id: id) else { return }
        store.applyLive { elements in
            guard let index = elements.firstIndex(where: { $0.id == id }) else { return }
            elements[index] = fresh
        }
    }

    private func eraseAt(_ scene: CGPoint) {
        guard case .erasing(var erased) = drag,
              let hit = BoardGeometry.topmostHit(scene, in: store.elements, tolerance: tolerance),
              // A flow card takes its screens with it, so it is deleted only with a confirmation.
              BoardFactory.flowID(fromLink: store.document.element(id: hit)?.link) == nil else { return }
        erased.insert(hit)
        let ids = store.ids
        store.applyLive { BoardEditing.delete([hit], in: &$0, ids: ids) }
        drag = .erasing(erased: erased)
    }
}
