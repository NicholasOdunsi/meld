import AppKit
import OrionAppCore
import OrionDesignSystem
import Quartz
import SwiftUI

/// A dropped file shows in QuickLook; otherwise a simple "Untitled" writing pad, saved as you type.
struct DocsPane: View {
    let projectID: String
    @Binding var droppedFile: URL?
    @Binding var droppedText: String?
    @State private var doc = WorkspaceDoc.empty
    @State private var lastLoaded: WorkspaceDoc?
    @State private var headerHeight: CGFloat = 0
    @Environment(\.colorScheme) private var scheme
    private let store = WorkspaceDocStore.standard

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
                pad
            }
        }
        .task(id: projectID) {
            guard !projectID.isEmpty else { lastLoaded = nil; doc = .empty; return }
            let fresh = store.load(projectID: projectID)
            lastLoaded = fresh
            doc = fresh
        }
        .onChange(of: doc) { _, new in
            // Only save real edits for a real project, never the initial load itself.
            guard !projectID.isEmpty, let lastLoaded, new != lastLoaded else { return }
            if (try? store.save(new, projectID: projectID)) != nil { self.lastLoaded = new }
        }
    }

    private func previewHeader(_ title: String) -> some View {
        HStack {
            Button {
                droppedFile = nil
                droppedText = nil
            } label: {
                HStack(spacing: OrionSpacing.xxs) { PixelIconView(.caretLeft); Text("Your doc") }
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
            TextField("Untitled", text: $doc.title)
                .textFieldStyle(.plain)
                .font(OrionFont.ui(size: 28, weight: .semibold))
            if doc.body.isEmpty {
                HStack(spacing: OrionSpacing.xs) {
                    Text("Start typing or")
                    Button(action: importFile) {
                        HStack(spacing: OrionSpacing.xxs) { PixelIconView(.fileArrowUp); Text("import a file") }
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
                TextEditor(text: $doc.body)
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
