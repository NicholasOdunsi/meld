import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// What deleting flow cards takes with it, in the words the confirmation uses. Mirrors
/// `set_canvas_items_deleted`: a design flow takes the screens of its plan that no other live design
/// flow uses; a site flow takes none.
enum FlowDeleteCopy {
    static func screenCount(deleting flowIDs: Set<String>, flows: [StreamFlow], screens: [StreamScreen]) -> Int {
        let ids = Set(flowIDs.map { $0.lowercased() })
        let design = flows.filter { $0.kind == .design }
        let leaving = Set(design.filter { ids.contains($0.id.lowercased()) }.flatMap { $0.plan.screens.map(\.key) })
        let staying = Set(design.filter { !ids.contains($0.id.lowercased()) }.flatMap { $0.plan.screens.map(\.key) })
        let keys = leaving.subtracting(staying)
        return screens.filter { $0.screenKey.map(keys.contains) ?? false }.count
    }

    static func title(flowCount: Int) -> String {
        flowCount == 1 ? "Delete this flow?" : "Delete \(flowCount) flows?"
    }

    static func message(screenCount: Int) -> String {
        switch screenCount {
        case 0: "It's removed from this project."
        case 1: "Its 1 screen is deleted with it."
        default: "Its \(screenCount) screens are deleted with it."
        }
    }
}

/// Asks before a delete that removes flow cards, drawn over the Canvas.
struct FlowDeleteCover: View {
    let store: BoardStore
    let frame: FrameModel

    var body: some View {
        if let request = store.pendingDelete {
            let count = FlowDeleteCopy.screenCount(
                deleting: request.flowIDs, flows: frame.visibleStream?.flows ?? [], screens: frame.visibleStream?.screens ?? [])
            ZStack {
                Color.black.opacity(0.25)
                    .ignoresSafeArea()
                    .contentShape(.rect)
                    .onTapGesture {}
                    .accessibilityHidden(true)
                OrionDialog(
                    title: Text(FlowDeleteCopy.title(flowCount: request.flowIDs.count)),
                    message: Text(FlowDeleteCopy.message(screenCount: count)),
                    actionTitle: "Delete",
                    isDestructive: true,
                    onCancel: store.cancelPendingDelete,
                    onConfirm: store.confirmPendingDelete
                ) {
                    EmptyView()
                }
            }
        }
    }
}
