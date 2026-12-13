// apps/mac/Sources/OrionAppCore/Canvas/SiteRouteMatcher.swift
import Foundation

/// Which code route a live page is on. Understands Next.js (`[id]`, `[...rest]`, `[[...rest]]`,
/// `(group)`) and React Router (`:id`, `*`) routes.
public enum SiteRouteMatcher {
    private enum Segment {
        case literal(String), parameter, catchAll, optionalCatchAll

        /// Higher is more specific.
        var rank: Int {
            switch self {
            case .literal: 3
            case .parameter: 2
            case .catchAll: 1
            case .optionalCatchAll: 0
            }
        }
    }

    public static func match(path: String, routes: [String]) -> String? {
        let parts = pathSegments(path)
        var best: (route: String, ranks: [Int])?
        for route in routes {
            guard let ranks = ranks(of: route, for: parts) else { continue }
            if let current = best, !current.ranks.lexicographicallyPrecedes(ranks) { continue }
            best = (route, ranks)
        }
        return best?.route
    }

    private static func ranks(of route: String, for path: [String]) -> [Int]? {
        let segments = routeSegments(route)
        var ranks: [Int] = []
        var index = 0
        for (position, segment) in segments.enumerated() {
            switch segment {
            case .catchAll, .optionalCatchAll:
                guard position == segments.count - 1 else { return nil }
                if case .catchAll = segment, index >= path.count { return nil }
                ranks.append(segment.rank)
                return ranks
            case .parameter:
                guard index < path.count else { return nil }
                ranks.append(segment.rank)
                index += 1
            case .literal(let text):
                guard index < path.count, path[index] == text else { return nil }
                ranks.append(segment.rank)
                index += 1
            }
        }
        return index == path.count ? ranks : nil
    }

    private static func pathSegments(_ path: String) -> [String] {
        let bare = path.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? ""
        return bare.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
    }

    private static func routeSegments(_ route: String) -> [Segment] {
        route.split(separator: "/").compactMap { raw -> Segment? in
            let part = String(raw)
            if part.hasPrefix("(") && part.hasSuffix(")") { return nil } // route groups aren't in the URL
            if part.hasPrefix("[[...") && part.hasSuffix("]]") { return .optionalCatchAll }
            if part.hasPrefix("[...") && part.hasSuffix("]") { return .catchAll }
            if part.hasPrefix("[") && part.hasSuffix("]") { return .parameter }
            if part == "*" { return .optionalCatchAll }
            if part.hasPrefix(":") && part.count > 1 { return .parameter }
            return .literal(part)
        }
    }
}
