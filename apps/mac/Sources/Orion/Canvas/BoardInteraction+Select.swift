import AppKit
import OrionAppCore

extension BoardInteraction {
    /// Hit tolerance: 6 points on screen, whatever the zoom.
    var tolerance: Double { 6 / store.camera.zoom }

    func selectDown(at point: CGPoint, modifiers: NSEvent.ModifierFlags, clickCount: Int) {
        if let (id, handle, box) = handleUnder(point) {
            store.beginChange()
            drag = .resizing(id: id, handle: handle, original: box)
            return
        }
        let scene = store.camera.toScene(point)
        if let hit = BoardGeometry.topmostHit(scene, in: store.elements, tolerance: tolerance),
           let element = store.document.element(id: hit), !element.isLocked {
            if clickCount == 2, element.kind == .text {
                store.select([hit])
                store.editingTextID = hit
                return
            }
            // A double-click plays a screen or flow card. Edit is the only way into the tweak panel.
            if clickCount >= 2, element.kind == .embeddable {
                store.select([hit])
                if CanvasCardClick.route(doubleClick: true, editButton: false) == .play {
                    onOpenScreen?(hit)
                }
                return
            }
            let group = groupOf(hit)
            if modifiers.contains(.shift) {
                store.select(store.selection.isSuperset(of: group) ? store.selection.subtracting(group) : store.selection.union(group))
            } else if !store.selection.contains(hit) {
                store.select(group)
            }
            if store.selection.contains(hit) {
                store.beginChange()
                drag = .moving(last: scene)
            }
            return
        }
        let keep = modifiers.contains(.shift) ? store.selection : []
        if !modifiers.contains(.shift) {
            foldOpenMaps()
            store.select([])
        }
        drag = .marquee(start: scene, additive: keep)
    }

    func selectDragged(to point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let scene = store.camera.toScene(point)
        switch drag {
        case .moving(let last):
            let delta = CGSize(width: scene.x - last.x, height: scene.y - last.y)
            let selection = store.selection
            let ids = store.ids
            store.applyLive { BoardEditing.move(selection, by: delta, in: &$0, ids: ids) }
            drag = .moving(last: scene)
        case .resizing(let id, let handle, let original):
            let rect = BoardHandles.resized(original, handle: handle, to: scene, keepAspect: modifiers.contains(.shift))
            let ids = store.ids
            store.applyLive { BoardEditing.resize(id, to: rect, in: &$0, ids: ids, measureText: BoardTextLayout.size(of:)) }
        case .creating(let id, let start, .text):
            placeText(id, from: start, to: scene)
        case .marquee(let start, let additive):
            let rect = CGRect(x: min(start.x, scene.x), y: min(start.y, scene.y), width: abs(scene.x - start.x), height: abs(scene.y - start.y))
            store.marquee = rect
            store.select(additive.union(BoardGeometry.ids(inside: rect, of: store.elements)))
        default:
            break
        }
    }

    func selectUp(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        switch drag {
        case .moving:
            let selection = store.selection
            let ids = store.ids
            store.applyLive { BoardEditing.assignFrames(BoardEditing.expanded(selection, in: $0), in: &$0, ids: ids) }
            store.endChange()
        case .resizing:
            store.endChange()
        case .marquee:
            store.marquee = nil
        default:
            break
        }
        drag = .none
    }

    func deleteSelection() {
        let selection = store.selection
        guard !selection.isEmpty else { return }
        let ids = store.ids
        store.edit { BoardEditing.delete(selection, in: &$0, ids: ids) }
        store.select([])
    }

    func duplicateSelection() {
        let selection = store.selection
        guard !selection.isEmpty else { return }
        let ids = store.ids
        var copies: Set<String> = []
        store.edit { copies = BoardEditing.duplicate(selection, in: &$0, ids: ids) }
        store.select(copies)
    }

    func selectAll() {
        store.select(Set(store.elements.filter { !$0.isDeleted && $0.containerID == nil }.map(\.id)))
    }

    /// The element and the rest of its outermost group.
    private func groupOf(_ id: String) -> Set<String> {
        guard let element = store.document.element(id: id), let outer = element.groupIDs.last else { return [id] }
        return Set(store.elements.filter { $0.groupIDs.contains(outer) }.map(\.id))
    }

    static let handleRadius: CGFloat = 6

    /// The one unrotated, unlocked selected element a resize handle can belong to,
    /// with its box in scene points and the handle box in view points.
    func selectedHandleBox() -> (id: String, box: CGRect, viewBox: CGRect)? {
        guard store.selection.count == 1, let id = store.selection.first,
              let element = store.document.element(id: id), element.angle == 0, !element.isLocked else { return nil }
        let box = BoardGeometry.box(of: element)
        return (id, box, store.camera.toView(box).insetBy(dx: -4, dy: -4))
    }

    /// Folds every open flow map back to its card. Fold, Esc, and a click on empty canvas do this.
    /// Clicking a screen in the map does not.
    func foldOpenMaps() {
        let open = store.elements.compactMap { element -> String? in
            guard !element.isDeleted, FlowCardState(element: element)?.expanded == true else { return nil }
            return element.id
        }
        guard !open.isEmpty else { return }
        let ids = store.ids
        store.edit { elements in
            for id in open {
                FlowCardShift.setExpanded(false, cardID: id, mapSize: .zero, in: &elements, ids: ids)
            }
        }
    }

    /// A resize handle under the pointer: one unrotated selected element only.
    func handleUnder(_ point: CGPoint) -> (String, BoardHandle, CGRect)? {
        guard let (id, box, viewBox) = selectedHandleBox(),
              let handle = BoardHandles.hit(point, rect: viewBox, radius: Double(Self.handleRadius)) else { return nil }
        return (id, handle, box)
    }
}
