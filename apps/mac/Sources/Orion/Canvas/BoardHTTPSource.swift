import Foundation
import OrionAppCore
import WebKit

/// Try the site directly. Only an unreachable site or a missing route needs the page.
@MainActor
final class BoardHTTPSource: BoardSource {
    private let origin: URL
    private weak var page: (any BoardSource)?
    private let cookies: () async -> [HTTPCookie]
    private let send: (URLRequest) async throws -> (Data, URLResponse)

    init(baseURL: URL, page: any BoardSource,
         cookies: @escaping () async -> [HTTPCookie] = {
             await WKWebsiteDataStore.default().httpCookieStore.allCookies()
         },
         send: @escaping (URLRequest) async throws -> (Data, URLResponse) = {
             try await URLSession.shared.data(for: $0, delegate: BoardRedirectPolicy())
         }) {
        origin = AppConfig.origin(of: baseURL)
        self.page = page
        self.cookies = cookies
        self.send = send
    }

    func readBoard(roomID: String) async -> BoardReadResult {
        switch await request(roomID: roomID) {
        case .reply(let json): BoardReadResult.parse(json)
        case .usePage: await page?.readBoard(roomID: roomID) ?? .failed
        case .failed: .failed
        }
    }

    func saveBoard(roomID: String, expectedRevision: Int, document: Data) async -> BoardSaveResult {
        guard let raw = String(data: document, encoding: .utf8),
              let body = try? JSONSerialization.data(withJSONObject: [
                  "expectedRevision": expectedRevision, "document": raw,
              ]) else { return .failed }
        switch await request(roomID: roomID, body: body) {
        case .reply(let json): return BoardSaveResult.parse(json)
        case .usePage:
            return await page?.saveBoard(roomID: roomID, expectedRevision: expectedRevision, document: document) ?? .failed
        case .failed: return .failed
        }
    }

    private enum Reply { case reply(String), usePage, failed }

    private func request(roomID: String, body: Data? = nil) async -> Reply {
        guard UUID(uuidString: roomID) != nil, let host = origin.host()?.lowercased() else { return .failed }
        let url = origin.appending(path: "api/rooms/\(roomID)/board")
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        if let body {
            request.httpMethod = "PUT"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        // Keep URLSession's own cookie jar out of the WebKit session.
        request.httpShouldHandleCookies = false
        let matching = await cookies().filter { cookie in
            let domain = cookie.domain.lowercased()
            let matches = domain == host || (domain.hasPrefix(".") && ("." + host).hasSuffix(domain))
            let path = cookie.path.hasSuffix("/") ? cookie.path : cookie.path + "/"
            return matches && (!cookie.isSecure || url.scheme == "https")
                && (url.path == cookie.path || url.path.hasPrefix(path))
                && (cookie.expiresDate ?? .distantFuture) > Date()
        }
        for (key, value) in HTTPCookie.requestHeaderFields(with: matching) {
            request.setValue(value, forHTTPHeaderField: key)
        }
        do {
            let (data, response) = try await send(request)
            guard let http = response as? HTTPURLResponse else { return .failed }
            if http.statusCode == 404 { return .usePage }
            guard http.statusCode == 200, let json = String(data: data, encoding: .utf8) else { return .failed }
            return .reply(json)
        } catch let error as URLError where error.code != .cancelled && !Task.isCancelled {
            return .usePage
        } catch {
            return .failed
        }
    }
}

// Never forward a board or its cookies to a redirect target.
private final class BoardRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
