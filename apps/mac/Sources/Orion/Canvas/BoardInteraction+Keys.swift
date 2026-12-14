import AppKit
import OrionAppCore

extension BoardInteraction {
    func handleKey(_ event: NSEvent) -> Bool {
        guard store.editingTextID == nil else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let command = flags.contains(.command)
        let shift = flags.contains(.shift)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

        switch event.keyCode {
        case 51, 117: deleteSelection(); return true                       // ⌫ ⌦
        case 53: onEscape?(); foldOpenMaps(); store.select([]); store.tool = .select; return true // esc
        case 123: nudge(dx: shift ? -10 : -1, dy: 0); return true
        case 124: nudge(dx: shift ? 10 : 1, dy: 0); return true
        case 125: nudge(dx: 0, dy: shift ? 10 : 1); return true
        case 126: nudge(dx: 0, dy: shift ? -10 : -1); return true
        case 18 where shift && !command: store.fitAll(); return true       // ⇧1
        default: break
        }

        if command {
            switch key {
            case "z": shift ? store.redo() : store.undo()
            case "a": selectAll()
            case "d": duplicateSelection()
            case "=", "+": store.zoom(to: BoardCamera.nextZoom(after: store.camera.zoom, zoomingIn: true))
            case "-": store.zoom(to: BoardCamera.nextZoom(after: store.camera.zoom, zoomingIn: false))
            case "0": store.zoom(to: 1)
            case "]": reorder(front: true)
            case "[": reorder(front: false)
            default: return false
            }
            return true
        }
        if flags.isDisjoint(with: [.control, .option, .command]), let tool = BoardTool.forShortcut(key) {
            store.tool = tool
            return true
        }
        return false
    }

    private func nudge(dx: Double, dy: Double) {
        let selection = store.selection
        guard !selection.isEmpty else { return }
        let ids = store.ids
        store.edit { BoardEditing.move(selection, by: CGSize(width: dx, height: dy), in: &$0, ids: ids) }
    }

    private func reorder(front: Bool) {
        let selection = store.selection
        guard !selection.isEmpty else { return }
        store.edit { front ? BoardEditing.bringToFront(selection, in: &$0) : BoardEditing.sendToBack(selection, in: &$0) }
    }
}
