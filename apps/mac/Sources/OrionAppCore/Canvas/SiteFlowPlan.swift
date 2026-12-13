import Foundation

/// The site map a Build read from a linked repo: up to 4 flows of up to 12 pages each.
/// `parse` takes the first `{"flows": …}` object in the Build's reply and checks it the way
/// a design flow plan is checked (spec 2b). Any broken rule rejects the whole reply.
/// The saved `plan` object matches `FlowPlan`: screens `{key,name,role,from,purpose,samplePath}`
/// and links `{from,to,label}`.
public struct SiteFlowPlan: Equatable, Sendable {
    public enum Role: String, Sendable { case main, side }

    public struct Page: Equatable, Sendable {
        public let route: String       // as written in code: "/products/[id]"
        public let samplePath: String  // a real path to open: "/products/gooseneck-kettle"
        public let name: String
        public let role: Role
        public let from: String?       // side pages only: the route it hangs under
    }

    public struct Link: Equatable, Sendable {
        public let from: String
        public let to: String
        public let label: String
    }

    public struct Flow: Equatable, Sendable {
        public let name: String
        public let pages: [Page]
        public let links: [Link]
    }

    public static let maxFlows = 4
    public static let maxPages = 12
    /// `save_site_flows` and `design_flows.plan` both reject a plan with more than this many links.
    public static let maxLinks = 40
    public static let maxLabel = 80
    public static let maxName = 120
    static let maxPathLength = 200
    static let maxReply = 100_000

    public let flows: [Flow]

    /// Distinct pages across every flow (a home page shared by two flows counts once).
    public var pageCount: Int { Set(flows.flatMap { $0.pages.map(\.route) }).count }

    public static func parse(reply: String?) -> SiteFlowPlan? {
        guard let reply, reply.utf16.count <= maxReply, let object = firstFlowsObject(in: reply),
              let rawFlows = object["flows"] as? [[String: Any]],
              (1...maxFlows).contains(rawFlows.count) else { return nil }
        var flows: [Flow] = []
        for raw in rawFlows {
            guard let flow = flow(from: raw) else { return nil }
            flows.append(flow)
        }
        let names = flows.map { $0.name.lowercased() }
        guard Set(names).count == names.count else { return nil }
        return SiteFlowPlan(flows: flows)
    }

    /// The `flows` argument of `window.__orionStream.saveSiteFlows`, as JSON text.
    public func wireJSON() -> String? {
        func nullable(_ value: String?) -> Any {
            if let value { return value }
            return NSNull()
        }
        let payload: [[String: Any]] = flows.map { flow in
            let screens: [[String: Any]] = flow.pages.map { page in
                ["key": page.route, "name": page.name, "role": page.role.rawValue,
                 "from": nullable(page.from), "purpose": NSNull(), "samplePath": page.samplePath]
            }
            let links: [[String: Any]] = flow.links.map { ["from": $0.from, "to": $0.to, "label": $0.label] }
            return ["name": flow.name, "plan": ["screens": screens, "links": links]]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: Validation

    private static func flow(from raw: [String: Any]) -> Flow? {
        guard let name = trimmed(raw["name"], max: maxName),
              let rawPages = raw["pages"] as? [[String: Any]],
              (1...maxPages).contains(rawPages.count) else { return nil }
        var pages: [Page] = []
        for rawPage in rawPages {
            guard let page = page(from: rawPage) else { return nil }
            pages.append(page)
        }
        let routes = pages.map(\.route)
        let known = Set(routes)
        guard known.count == routes.count, pages.contains(where: { $0.role == .main }) else { return nil }
        let parents = Dictionary(uniqueKeysWithValues: pages.compactMap { page in page.from.map { (page.route, $0) } })
        for page in pages where page.role == .side {
            guard let from = page.from, from != page.route, known.contains(from),
                  reachesMain(page.route, parents: parents, pages: pages) else { return nil }
        }
        let rawLinks = raw["links"] as? [[String: Any]] ?? []
        guard rawLinks.count <= maxLinks else { return nil }
        var links: [Link] = []
        var seen: Set<String> = []
        for rawLink in rawLinks {
            guard let from = rawLink["from"] as? String, let to = rawLink["to"] as? String,
                  known.contains(from), known.contains(to), from != to,
                  let label = trimmed(rawLink["label"], max: maxLabel) else { return nil }
            // Duplicate (from, to) pairs keep the first label.
            guard seen.insert(from + "\u{1f}" + to).inserted else { continue }
            links.append(Link(from: from, to: to, label: label))
        }
        return Flow(name: name, pages: pages, links: links)
    }

    private static func page(from raw: [String: Any]) -> Page? {
        guard let route = trimmed(raw["route"], max: maxPathLength), isRoute(route),
              let name = trimmed(raw["name"], max: maxName),
              let roleText = raw["role"] as? String, let role = Role(rawValue: roleText) else { return nil }
        let from: String?
        switch raw["from"] {
        case nil, is NSNull: from = nil
        case let text as String: from = text.trimmingCharacters(in: .whitespacesAndNewlines)
        default: return nil
        }
        guard (role == .main) == (from == nil) else { return nil }
        let given = trimmed(raw["samplePath"], max: maxPathLength)
        let samplePath: String
        if let given {
            samplePath = given
        } else if !isDynamic(route) {
            samplePath = route
        } else {
            return nil
        }
        guard isSamplePath(samplePath) else { return nil }
        return Page(route: route, samplePath: samplePath, name: name, role: role, from: from)
    }

    /// A side page must hang, through other side pages, under a main page.
    private static func reachesMain(_ route: String, parents: [String: String], pages: [Page]) -> Bool {
        let roles = Dictionary(uniqueKeysWithValues: pages.map { ($0.route, $0.role) })
        var current = route
        for _ in 0..<pages.count {
            guard let parent = parents[current] else { return false }
            if roles[parent] == .main { return true }
            current = parent
        }
        return false
    }

    private static func trimmed(_ value: Any?, max: Int) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, text.count <= max else { return nil }
        return text
    }

    static func isRoute(_ text: String) -> Bool {
        text.hasPrefix("/") && !text.hasPrefix("//") && !text.contains("://")
            && !text.contains(where: { $0.isWhitespace || $0 == "?" || $0 == "#" })
    }

    static func isDynamic(_ route: String) -> Bool {
        route.contains("[") || route.split(separator: "/").contains { $0.hasPrefix(":") || $0 == "*" }
    }

    static func isSamplePath(_ text: String) -> Bool {
        isRoute(text) && !isDynamic(text) && !text.contains("]")
    }

    // MARK: Finding the JSON

    private static let openBrace = UInt8(ascii: "{")
    private static let closeBrace = UInt8(ascii: "}")
    private static let quote = UInt8(ascii: "\"")
    private static let backslash = UInt8(ascii: "\\")

    /// The first balanced `{…}` in `text` that is a JSON object with a `flows` key.
    static func firstFlowsObject(in text: String) -> [String: Any]? {
        let bytes = Array(text.utf8)
        var start = 0
        while start < bytes.count, let open = bytes[start...].firstIndex(of: openBrace) {
            if let close = matchingClose(bytes, from: open),
               let object = try? JSONSerialization.jsonObject(with: Data(bytes[open...close])) as? [String: Any],
               object["flows"] != nil {
                return object
            }
            start = open + 1
        }
        return nil
    }

    private static func matchingClose(_ bytes: [UInt8], from open: Int) -> Int? {
        var depth = 0
        var inString = false
        var escaped = false
        for index in open..<bytes.count {
            let byte = bytes[index]
            if inString {
                if escaped {
                    escaped = false
                } else if byte == backslash {
                    escaped = true
                } else if byte == quote {
                    inString = false
                }
                continue
            }
            if byte == quote {
                inString = true
            } else if byte == openBrace {
                depth += 1
            } else if byte == closeBrace {
                depth -= 1
                if depth == 0 { return index }
            }
        }
        return nil
    }
}
