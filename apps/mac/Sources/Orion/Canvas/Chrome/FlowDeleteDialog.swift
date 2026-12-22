import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// What deleting flow cards takes with it, in the words the confirmation uses. Mirrors
/// `set_canvas_items_deleted`: a design flow takes the screens of its plan that no other live design
/// flow uses; a site flow takes none.
enum FlowDeleteCopy {
    /// Per deleted flow, the ids (lowercased) of the screens it takes with it.
    ///
    /// `remembered` is what each flow took when it was last deleted. Screens and flows are listed
    /// separately, so just after an undo the list may still lack the flow, or some of its screens.
    static func takenScreens(deleting flowIDs: Set<String>, flows: [StreamFlow], screens: [StreamScreen],
                             remembered: [String: Set<String>] = [:]) -> [String: Set<String>] {
        let ids = Set(flowIDs.map { $0.lowercased() })
        let design = flows.filter { $0.kind == .design }
        let staying = Set(design.filter { !ids.contains($0.id.lowercased()) }.flatMap { $0.plan.screens.map(\.key) })
        var taken = remembered.filter { ids.contains($0.key) }
        for flow in design where ids.contains(flow.id.lowercased()) {
            let id = flow.id.lowercased()
            let keys = Set(flow.plan.screens.map(\.key)).subtracting(staying)
            let listed = Set(screens.filter { $0.screenKey.map(keys.contains) ?? false }.map { $0.id.lowercased() })
            // A listed screen speaks for itself; only the ones not listed come from last time.
            taken[id] = listed.union((taken[id] ?? []).subtracting(screens.map { $0.id.lowercased() }))
        }
        return taken
    }

    /// Screens the delete removes: those the flows take, plus loose screen frames deleted with them.
    static func screenCount(deleting flowIDs: Set<String>, looseScreenIDs: Set<String> = [],
                            flows: [StreamFlow], screens: [StreamScreen],
                            remembered: [String: Set<String>] = [:]) -> Int {
        let taken = takenScreens(deleting: flowIDs, flows: flows, screens: screens, remembered: remembered).values
            .reduce(into: Set<String>()) { $0.formUnion($1) }
        return taken.union(looseScreenIDs.map { $0.lowercased() }).count
    }

    static func title(flowCount: Int) -> String {
        flowCount == 1 ? "Delete this flow?" : "Delete \(flowCount) flows?"
    }

    static func message(screenCount: Int) -> String {
        switch screenCount {
        case 0: "It's removed from this project."
        case 1: "1 screen is deleted with it."
        default: "\(screenCount) screens are deleted with it."
        }
    }
}

/// Asks before a delete that removes flow cards, drawn over the Canvas.
struct FlowDeleteCover: View {
    let store: BoardStore
    let frame: FrameModel

    var body: some View {
        if let request = store.pendingDelete {
            let flows = frame.visibleStream?.flows ?? []
            let screens = frame.visibleStream?.screens ?? []
            let remembered = store.items.flowScreens
            let count = FlowDeleteCopy.screenCount(
                deleting: request.flowIDs, looseScreenIDs: request.screenIDs, flows: flows, screens: screens,
                remembered: remembered)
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
                    onConfirm: {
                        store.confirmPendingDelete(flowScreens: FlowDeleteCopy.takenScreens(
                            deleting: request.flowIDs, flows: flows, screens: screens, remembered: remembered))
                    }
                ) {
                    EmptyView()
                }
            }
        }
    }
}
