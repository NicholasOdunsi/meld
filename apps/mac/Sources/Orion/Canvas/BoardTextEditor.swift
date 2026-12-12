import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The text box shown while a text element is being typed. Commits on Return, Esc, or losing focus.
struct BoardTextEditor: View {
    let store: BoardStore
    let interaction: BoardInteraction
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let id = store.editingTextID, let element = store.document.element(id: id) {
                let origin = store.camera.toView(CGPoint(x: element.x, y: element.y))
                TextField("", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(BoardTextLayout.swiftUIFont(size: element.fontSize * store.camera.zoom, family: element.fontFamily))
                    .fixedSize()
                    .frame(minWidth: 40 * store.camera.zoom, alignment: .topLeading)
                    .focused($focused)
                    .onAppear { draft = element.text; focused = true }
                    .onChange(of: draft) { _, text in interaction.updateLiveText(text) }
                    .onSubmit { interaction.commitText(draft) }
                    .onExitCommand { interaction.commitText(draft) }
                    .onChange(of: focused) { _, isFocused in if !isFocused { interaction.commitText(draft) } }
                    .offset(x: origin.x, y: origin.y)
                    .id(id)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Only the text field takes clicks; the rest of the board stays reachable underneath.
        .allowsHitTesting(store.editingTextID != nil)
    }
}
