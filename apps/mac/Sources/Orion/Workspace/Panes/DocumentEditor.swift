import AppKit
import OrionAppCore
import SwiftUI

/// The outer scroll view owns scrolling so the document title travels with the body.
struct DocumentEditor: NSViewRepresentable {
    let docs: WorkspaceDocsModel
    let entry: WorkspaceDocuments.Entry
    let minimumHeight: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(docs: docs, id: entry.id) }

    func makeNSView(context: Context) -> NSTextView {
        let view = NSTextView()
        view.isRichText = true
        view.importsGraphics = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = true
        view.textContainer?.widthTracksTextView = true
        view.delegate = context.coordinator
        // File drops belong to the workspace, even over existing text.
        view.unregisterDraggedTypes()
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        let coordinator = context.coordinator
        if coordinator.displayed?.body != entry.doc.body || coordinator.displayed?.richText != entry.doc.richText {
            view.textStorage?.setAttributedString(entry.doc.content)
            view.textColor = .textColor
            if entry.doc.body.isEmpty { view.font = .systemFont(ofSize: 15) }
            coordinator.displayed = entry.doc
        }
        if docs.focusRequest == entry.id {
            Task { @MainActor in
                guard docs.focusRequest == entry.id, docs.current?.id == entry.id, let window = view.window else { return }
                docs.focusRequest = nil
                window.makeFirstResponder(view)
                let end = view.string.utf16.count
                view.setSelectedRange(NSRange(location: end, length: 0))
                view.typingAttributes = [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.textColor]
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: NSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0,
              let layout = view.layoutManager, let container = view.textContainer else { return nil }
        container.containerSize = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let height = max(layout.usedRect(for: container).maxY, layout.extraLineFragmentRect.maxY)
        return CGSize(width: width, height: max(minimumHeight, ceil(height) + view.textContainerInset.height * 2))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let docs: WorkspaceDocsModel
        let id: UUID
        var displayed: WorkspaceDoc?

        init(docs: WorkspaceDocsModel, id: UUID) {
            self.docs = docs
            self.id = id
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, let entry = docs.current,
                  entry.id == id, !docs.isImporting else { return }
            var updated = entry.doc
            updated.setContent(view.attributedString())
            displayed = updated
            docs.replace(entry, with: updated)
        }
    }
}
