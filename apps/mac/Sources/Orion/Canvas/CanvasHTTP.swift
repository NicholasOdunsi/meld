import Foundation
import OrionAppCore
import WebKit

@MainActor
struct CanvasHTTP {
    private let origin: URL
    private let cookies: () async -> [HTTPCookie]
    private let send: (URLRequest) async throws -> (Data, URLResponse)

    init(baseURL: URL,
         cookies: @escaping () async -> [HTTPCookie] = {
             await WKWebsiteDataStore.default().httpCookieStore.allCookies()
         },
         send: @escaping (URLRequest) async throws -> (Data, URLResponse) = {
             try await URLSession.shared.data(for: $0, delegate: CanvasRedirectPolicy())
         }) {
        origin = AppConfig.origin(of: baseURL)
        self.cookies = cookies
        self.send = send
    }

    enum Reply { case reply(String), usePage, failed }

    func request(roomID: String, path: String, query: [URLQueryItem] = [], body: Data? = nil) async -> Reply {
        guard UUID(uuidString: roomID) != nil, let host = origin.host()?.lowercased() else { return .failed }
        var url = origin.appending(path: "api/rooms/\(roomID)/\(path)")
        if !query.isEmpty { url.append(queryItems: query) }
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

// Never forward Canvas data or cookies to a redirect target.
final class CanvasRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}

extension CanvasHTTP {
    // A Mac update can arrive before the server can save edits made locally.
    // Probe once in the background, without cookies or any screen content.
    func supportsScreenVersions(roomID: String, screenID: String) async -> Bool {
        guard UUID(uuidString: roomID) != nil, UUID(uuidString: screenID) != nil else { return false }
        let url = origin.appending(path: "api/rooms/\(roomID)/screens/\(screenID)/version")
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.httpShouldHandleCookies = false
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await send(request), let http = response as? HTTPURLResponse else { return false }
        return http.statusCode == 204 && http.value(forHTTPHeaderField: "X-Orion-Screen-Version") == "1"
    }

    func readLive(roomID: String, ids: [String], flow: Bool) async -> String? {
        guard let first = ids.first, ids.count <= 12,
              ids.allSatisfy({ $0.wholeMatch(of: /[a-z][a-z0-9_-]{0,63}/) != nil }) else { return nil }
        let route = flow ? "live-flow" : "live-screen/\(first)"
        let query = flow ? [URLQueryItem(name: "screens", value: ids.joined(separator: ","))] : []
        guard case .reply(let json) = await request(roomID: roomID, path: route, query: query),
              let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return nil }
        if flow {
            guard let records = object["records"] as? [[String: Any]], records.count == ids.count,
                  records.allSatisfy({ $0["status"] as? String == "ok" }) else { return nil }
        } else {
            guard let status = object["status"] as? String, status == "ok" || status == "absent" else { return nil }
        }
        return json
    }
}
