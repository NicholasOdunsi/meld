import OrionAppCore
import SwiftUI
import WebKit
import UniformTypeIdentifiers

/// A local editor with no access to the app's authenticated web view or its bridge.
/// DocsPane keys this view by entry ID so switching drafts also resets undo history.
struct DocumentEditor: NSViewRepresentable {
    let docs: WorkspaceDocsModel
    let entry: WorkspaceDocuments.Entry
    @Binding var failed: Bool
    /// A document file dropped on the editor opens as its own doc.
    var openDocument: (@MainActor (URL) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(docs: docs, entry: entry, failed: $failed)
    }

    func makeNSView(context: Context) -> WKWebView {
        makeWebView(coordinator: context.coordinator)
    }

    func makeWebView(coordinator: Coordinator) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(coordinator, name: "docs")
        let view = DocsWebView(frame: .zero, configuration: config)
        view.openDocument = openDocument
        view.navigationDelegate = coordinator
        view.uiDelegate = coordinator
        view.setValue(false, forKey: "drawsBackground")
        docs.attach(coordinator)
        coordinator.open(in: view)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        (view as? DocsWebView)?.openDocument = openDocument
        context.coordinator.display(entry, in: view)
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.detach()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "docs")
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        private let docs: WorkspaceDocsModel
        private var displayed: WorkspaceDocuments.Entry
        private let failed: Binding<Bool>
        private let page = WorkspaceArt.resource("editor", extension: "html")
        private weak var webView: WKWebView?
        var window: NSWindow? { webView?.window }
        private var ready = false
        private var loading = false
        private var revision = 0

        init(docs: WorkspaceDocsModel, entry: WorkspaceDocuments.Entry, failed: Binding<Bool>) {
            self.docs = docs
            self.displayed = entry
            self.failed = failed
        }

        func open(in view: WKWebView) {
            webView = view
            ready = false
            guard let page else {
                Task { @MainActor in failed.wrappedValue = true }
                return
            }
            view.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }

        func detach() {
            if docs.editor === self { docs.editor = nil }
            webView = nil
        }

        /// Cross the WebKit process boundary before tearing down the old editor.
        /// The last change message may still be in flight, or its disk write may have failed.
        func flush() async throws -> Bool {
            guard ready, !loading, let webView, docs.current?.id == displayed.id else { return true }
            let generation = revision
            let result = try await webView.callAsyncJavaScript(
                "return await window.flushDocument()", arguments: [:], in: nil, contentWorld: .page
            )
            guard docs.editor === self, generation == revision, let current = docs.current,
                  current.id == displayed.id else { return false }
            guard let content = result as? [String: String],
                  let body = content["body"], let html = content["html"] else { return true }
            guard current.doc.body == displayed.doc.body, current.doc.html == displayed.doc.html else { return false }
            let updated = current.doc.updatingContent(body: body, html: html)
            if updated == current.doc { return true }
            guard docs.replace(current, with: updated) else { return false }
            displayed = .init(id: current.id, doc: updated)
            return true
        }

        func formattedSelection(_ format: SelectionFormat, in entry: WorkspaceDocuments.Entry) async -> WorkspaceDoc? {
            guard ready, !loading, entry == displayed, let webView,
                  let result = try? await webView.callAsyncJavaScript(
                    "return window.formatSelection(command)", arguments: ["command": format.command],
                    in: nil, contentWorld: .page
                  ) as? [String: String],
                  let html = result["html"], let body = result["body"] else { return nil }
            return entry.doc.updatingContent(body: body, html: html)
        }

        func display(_ entry: WorkspaceDocuments.Entry, in view: WKWebView) {
            guard entry.id == displayed.id else { return }
            let changed = entry.doc.body != displayed.doc.body || entry.doc.html != displayed.doc.html
            displayed = entry
            // A native title edit or an echo of a keystroke must not reset the caret.
            if ready && changed { load(in: view) }
        }

        private func load(in view: WKWebView) {
            loading = true
            let doc = displayed.doc
            var payload = ["body": doc.body]
            payload["html"] = doc.html
            if doc.importFailed == true {
                payload["placeholder"] = "No readable text was found. You can type here."
            }
            revision += 1
            let generation = revision
            Task { @MainActor [weak self] in
                guard let self, generation == self.revision else { return }
                do {
                    _ = try await view.callAsyncJavaScript("window.loadDocument(payload)", arguments: ["payload": payload],
                                                           in: nil, contentWorld: .page)
                } catch {
                    if generation == self.revision { self.failed.wrappedValue = true }
                }
                guard generation == self.revision else { return }
                self.loading = false
                if self.docs.focusRequest == self.displayed.id, self.docs.current?.id == self.displayed.id {
                    self.docs.focusRequest = nil
                    view.window?.makeFirstResponder(view)
                    _ = try? await view.evaluateJavaScript("document.querySelector('[contenteditable=true]')?.focus()")
                }
            }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let view = message.webView,
                  let data = message.body as? [String: Any] else { return }
            switch data["type"] as? String {
            case "ready":
                ready = true
                load(in: view)
            case "change":
                guard ready, !loading, let current = docs.current,
                      current.id == displayed.id, current.doc.html == displayed.doc.html,
                      current.doc.body == displayed.doc.body,
                      let text = data["body"] as? String, let html = data["html"] as? String else { return }
                let next = current.doc.updatingContent(body: text, html: html)
                if docs.replace(current, with: next) {
                    displayed = .init(id: current.id, doc: next)
                }
            default: break
            }
        }

        func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                     initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
            guard frame.isMainFrame else { return nil }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.png, .jpeg, .webP, .gif]
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            return await panel.begin() == .OK ? panel.urls : nil
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            action.targetFrame?.isMainFrame == true && action.request.url == page ? .allow : .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if !ready { failed.wrappedValue = true }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            failed.wrappedValue = true
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            open(in: webView)
        }
    }
}

/// The Docs editor's web view. WebKit takes every file drag itself and the page then
/// discards it, so a PDF dropped on an open doc did nothing (SwiftUI's `onDrop` around
/// the web view never fires). Document files open as their own doc instead; pictures
/// and text still reach the editor.
final class DocsWebView: WKWebView {
    var openDocument: (@MainActor (URL) -> Void)?
    private var handlingDocumentDrop = false

    /// The first dropped file that isn't a picture.
    static func documentURL(in urls: [URL]) -> URL? {
        urls.first { url in
            url.isFileURL && !(UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false)
        }
    }

    private func documentURL(_ info: NSDraggingInfo) -> URL? {
        guard openDocument != nil else { return nil }
        let urls = info.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        return Self.documentURL(in: urls)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        documentURL(sender) == nil ? super.draggingEntered(sender) : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        documentURL(sender) == nil ? super.draggingUpdated(sender) : .copy
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        documentURL(sender) == nil ? super.prepareForDragOperation(sender) : true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let openDocument, let url = documentURL(sender) else {
            return super.performDragOperation(sender)
        }
        handlingDocumentDrop = true
        openDocument(url)
        return true
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if handlingDocumentDrop {
            handlingDocumentDrop = false
            return
        }
        super.concludeDragOperation(sender)
    }
}
