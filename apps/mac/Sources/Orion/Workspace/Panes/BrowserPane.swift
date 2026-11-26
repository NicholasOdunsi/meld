import OrionAppCore
import OrionDesignSystem
import SwiftUI
import WebKit

/// A plain web view with an address field. Typing text that isn't a link searches the web.
struct BrowserPane: View {
    @Binding var url: URL?
    @State private var address = ""
    @State private var page = WebPage()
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
            WebView(page)
        }
        .onChange(of: url, initial: true) { _, new in
            guard let new else { return }
            address = new.absoluteString
            _ = page.load(URLRequest(url: new))
        }
        .onChange(of: page.url) { _, new in if let new { address = new.absoluteString } }
    }

    private func go() {
        switch DropClassifier.classify(text: address) {
        case .webLink(let link), .githubRepo(_, _, let link):
            url = link
        default:
            var search = URLComponents(string: "https://duckduckgo.com/")!
            search.queryItems = [URLQueryItem(name: "q", value: address)]
            url = search.url
        }
    }
}
