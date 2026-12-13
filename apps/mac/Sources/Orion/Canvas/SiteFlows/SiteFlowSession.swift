import Foundation
import Observation
import OrionAppCore

/// Which GitHub flow card runs the live site for each Star, and which page that site is on.
/// Only one card per Star is live, to keep the Mac fast. The others show pictures.
@MainActor
@Observable
final class SiteFlowSession {
    static let shared = SiteFlowSession()

    private(set) var lastPlayed: [String: String] = [:]
    private(set) var paths: [String: String] = [:]

    func markPlayed(flowID: String, starID: String) {
        lastPlayed[starID.lowercased()] = flowID.lowercased()
    }

    /// The card last played, or the Star's first flow before any card was played.
    func liveFlowID(starID: String, siteFlowIDs: [String]) -> String? {
        let ids = siteFlowIDs.map { $0.lowercased() }
        if let played = lastPlayed[starID.lowercased()], ids.contains(played) { return played }
        return ids.first
    }

    func notePath(_ path: String, starID: String) { paths[starID.lowercased()] = path }

    func path(starID: String) -> String? { paths[starID.lowercased()] }

    /// The route (node key) the live page is on, among `routes`. Expanded site maps outline it.
    func currentRoute(starID: String, routes: [String]) -> String? {
        path(starID: starID).flatMap { SiteRouteMatcher.match(path: $0, routes: routes) }
    }
}
