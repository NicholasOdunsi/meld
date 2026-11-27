import OrionAppCore
import OrionDesignSystem
import SwiftUI
import WebKit

/// A plain web view with an address field. Typing text that isn't a link searches the web.
struct BrowserPane: View {
    @Binding var url: URL?
    /// Hands Waly this pane's capture on appear, and `nil` on disappear.
    var register: (WalyPaneCapture?) -> Void = { _ in }
    @State private var address = ""
    @State private var page = WebPage()
    @State private var webFrame = WalyFrameBox()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: OrionSpacing.xs) {
                Button { _ = page.reload() } label: { PixelIconView(.arrowClockwise) }.buttonStyle(.plain)
                PixelIconView(page.url?.scheme == "https" ? .lock : .globe)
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
                let local = rect.offsetBy(dx: -frame.minX, dy: -frame.minY)
                    .intersection(CGRect(origin: .zero, size: frame.size))
                guard !local.isNull, local.width > 2, local.height > 2 else { return (nil, nil) }
                let png = (try? await page.exported(as: .image(region: .rect(local)))).flatMap(WalyCapture.png)
                let detail = try? await page.callJavaScript(WalyCapture.elementScript,
                                                            arguments: ["x": local.midX, "y": local.midY]) as? String
                return (png, detail)
            })
        }
        .onDisappear { register(nil) }
        .onChange(of: url, initial: true) { _, new in
            guard let new else { return }
            navigate(to: new)
        }
        .onChange(of: page.url) { _, new in if let new { address = new.absoluteString } }
    }

    private func go() {
        let destination: URL?
        switch DropClassifier.classify(text: address) {
        case .webLink(let link), .githubRepo(_, _, let link):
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
        _ = page.load(URLRequest(url: destination))
    }
}
