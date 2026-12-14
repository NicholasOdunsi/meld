import OrionAppCore
import WebKit

@MainActor
final class RuntimeSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "orion-runtime"
    private let store: RuntimeStore
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(store: RuntimeStore) {
        self.store = store
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let id = ObjectIdentifier(urlSchemeTask)
        tasks[id] = Task {
            defer { tasks[id] = nil }
            guard let url = urlSchemeTask.request.url, let data = await bytes(for: url) else {
                if !Task.isCancelled { urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist)) }
                return
            }
            guard !Task.isCancelled else { return }
            urlSchemeTask.didReceive(URLResponse(url: url, mimeType: "text/javascript", expectedContentLength: data.count,
                                                textEncodingName: "utf-8"))
            urlSchemeTask.didReceive(data)
            urlSchemeTask.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        tasks.removeValue(forKey: ObjectIdentifier(urlSchemeTask))?.cancel()
    }

    private func bytes(for url: URL) async -> Data? {
        let hash = url.deletingPathExtension().lastPathComponent
        guard url.absoluteString == "\(Self.scheme)://bundle/\(hash).js" else { return nil }
        return await store.data(for: hash)
    }
}
