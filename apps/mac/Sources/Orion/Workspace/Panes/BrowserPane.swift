import OrionAppCore
import OrionDesignSystem
import SwiftUI
import WebKit

/// A plain web view with an address field. Typing text that isn't a link searches the web.
struct BrowserPane: View {
    @Binding var url: URL?
    var reload = 0
    var navigation = 0
    var pageChanged: (URL?) -> Void = { _ in }
    var pageLoaded: (URL) -> Void = { _ in }
    var pageFailed: (URL) -> Void = { _ in }
    /// Hands Waly this pane's capture on appear, and `nil` on disappear.
    var register: (WalyPaneCapture?) -> Void = { _ in }
    @State private var address = ""
    @State private var page = WebPage()
    @State private var webFrame = WalyFrameBox()
    @State private var loadTask: Task<Void, Never>?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: OrionSpacing.xs) {
                Button { _ = page.reload() } label: { OrionIconView(.arrowClockwise) }.buttonStyle(.plain)
                OrionIconView(page.url?.scheme == "https" ? .lock : .globe)
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                TextField("Search or type a URL", text: $address)
                    .textFieldStyle(.plain)
                    .onSubmit(go)
            }
            .font(OrionFont.ui(size: 12))
            .padding(.horizontal, OrionSpacing.sm).padding(.vertical, OrionSpacing.xs)
            .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: RoundedRectangle(cornerRadius: OrionRadius.small))
            .padding(OrionSpacing.xs)
            .padding(.trailing, OrionSpacing.xl)
            WebView(page)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(WorkspaceToolDrag.coordinateSpace)) } action: { webFrame.rect = $0 }
        }
        .onAppear {
            // Captures only the page and the frame box, never `self`: the model keeps
            // this closure, and `self.register` holds the model.
            let page = page
            let webFrame = webFrame
            register(WalyPaneCapture { rect in
                let frame = webFrame.rect
                return await WalyCapture.browser(page, rect: rect, frame: frame)
            })
        }
        .onDisappear { loadTask?.cancel(); register(nil) }
        .onChange(of: url, initial: true) { _, new in
            if let new {
                navigate(to: new)
            } else {
                loadTask?.cancel()
                _ = page.load(nil as URL?)
                address = ""
            }
        }
        .onChange(of: page.url) { _, new in
            pageChanged(new)
            if let new { address = new.absoluteString }
        }
        .onChange(of: reload) { _, _ in
            // Preserve the current page once it has loaded inside the preview.
            _ = page.reload()
        }
        .onChange(of: navigation) { _, _ in
            if let url { navigate(to: url) }
        }
    }

    private func go() {
        let destination: URL?
        let item = DropClassifier.classify(text: address)
        switch item {
        case .githubRepo(_, _, let link), .webLink(let link):
            destination = link
        default:
            var search = URLComponents(string: "https://duckduckgo.com/")!
            search.queryItems = [URLQueryItem(name: "q", value: address)]
            destination = search.url
        }
        guard let destination else { return }
        if destination == url {
            navigate(to: destination)
        } else {
            url = destination
        }
    }

    private func navigate(to destination: URL) {
        address = destination.absoluteString
        loadTask?.cancel()
        let events = page.load(URLRequest(url: destination))
        loadTask = Task {
            do {
                for try await event in events where event == .finished {
                    if !Task.isCancelled, let current = page.url { pageLoaded(current) }
                    return
                }
            } catch {
                if !Task.isCancelled { pageFailed(destination) }
            }
        }
    }
}
