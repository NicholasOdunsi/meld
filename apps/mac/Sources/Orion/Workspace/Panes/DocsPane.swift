import AppKit
import OrionAppCore
import OrionDesignSystem
import Quartz
import SwiftUI

/// A dropped file shows in Quick Look. Drafts are saved locally as you type.
struct DocsPane: View {
    let docs: WorkspaceDocsModel
    @Binding var droppedFile: URL?
    @Binding var droppedText: String?
    @State private var headerHeight: CGFloat = 0
    @Environment(\.colorScheme) private var scheme
    private var doc: WorkspaceDoc { docs.current?.doc ?? .empty }

    var body: some View {
        Group {
            if let droppedFile {
                VStack(spacing: 0) {
                    previewHeader(droppedFile.lastPathComponent)
                    QuickLookView(url: droppedFile)
                }
            } else if let droppedText {
                VStack(spacing: 0) {
                    previewHeader("Dropped text")
                    ScrollView {
                        Text(droppedText)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(OrionSpacing.md)
                    }
                }
            } else {
                pad.id(docs.current?.id)
            }
        }
    }

    private func binding(_ field: WritableKeyPath<WorkspaceDoc, String>) -> Binding<String> {
        let id = docs.current?.id
        return Binding(
            get: { docs.current?.doc[keyPath: field] ?? "" },
            set: { value in
                guard let current = docs.current, current.id == id else { return }
                var updated = current.doc
                guard updated[keyPath: field] != value else { return }
                updated[keyPath: field] = value
                docs.replace(current, with: updated)
            }
        )
    }

    private func previewHeader(_ title: String) -> some View {
        HStack {
            Button {
                droppedFile = nil
                droppedText = nil
            } label: {
                HStack(spacing: OrionSpacing.xxs) { OrionIconView(.caretLeft); Text("Your doc") }
            }
            .buttonStyle(.plain)
            Spacer()
            Text(title).foregroundStyle(.secondary)
        }
        .font(OrionFont.ui(size: 12))
        .padding(OrionSpacing.xs)
        .padding(.trailing, OrionSpacing.xl)
    }

    private var pad: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(alignment: .leading, spacing: OrionSpacing.xs) {
                    padHeader
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                    growingEditor(minimumHeight: max(0, viewport.size.height - headerHeight - OrionSpacing.lg * 2 - OrionSpacing.xs))
                }
                .padding(.horizontal, OrionSpacing.xxl)
                .padding(.vertical, OrionSpacing.xl)
                .frame(maxWidth: OrionSize.contentWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .background(CompactScrollerProbe(hidesWhenContentFits: true))
            }
        }
    }

    private var padHeader: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                TextField("Untitled", text: binding(\.title))
                    .textFieldStyle(.plain)
                    .font(OrionFont.ui(size: 28, weight: .semibold))
                if docs.documents.entries.count > 1 {
                    Menu("Documents") {
                        ForEach(docs.documents.entries) { entry in
                            Button(entry.doc.title.isEmpty ? "Untitled" : entry.doc.title) { docs.select(entry.id) }
                        }
                    }
                    .fixedSize()
                    .font(OrionFont.ui(size: 13))
                }
            }
            if let error = docs.saveError {
                Text(error).font(.caption).foregroundStyle(.secondary)
            }
            if doc.body.isEmpty {
                HStack(spacing: OrionSpacing.xs) {
                    Text("Start typing or")
                    Button(action: importFile) {
                        HStack(spacing: OrionSpacing.xxs) { OrionIconView(.fileArrowUp); Text("import a file") }
                            .padding(.horizontal, OrionSpacing.xs).padding(.vertical, OrionSpacing.xxs)
                            .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .rect(cornerRadius: OrionRadius.small))
                    }
                    .buttonStyle(.plain)
                }
                .font(OrionFont.ui(size: 14))
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The measuring text grows the editor with its content, so only the outer
    /// document scrolls and the title travels with the body.
    private func growingEditor(minimumHeight: CGFloat) -> some View {
        Text(doc.body + "\n ")
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, OrionSpacing.xs)
            .hidden()
            .accessibilityHidden(true)
            .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .topLeading)
            .overlay {
                TextEditor(text: binding(\.body))
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .scrollDisabled(true)
            }
            .font(OrionFont.ui(size: 15))
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        if panel.runModal() == .OK { droppedFile = panel.url }
    }
}

private struct QuickLookView: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        view.previewItem = url as NSURL
        return view
    }
    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) { view.close() }
    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL) != url as NSURL { view.previewItem = url as NSURL }
    }
}
