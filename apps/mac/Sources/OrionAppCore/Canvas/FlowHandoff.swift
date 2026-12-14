import Foundation

/// Which flow a screen belongs to, the path a card shows while play crosses flows, and where
/// Play whole app starts.
///
/// A screen belongs to the design flow whose plan lists its key. When more than one plan lists it,
/// the older flow owns it: the one whose listed screens were created first, and if those dates
/// match, the flow that appears first.
public enum FlowHandoff {
    /// Between flow names in a card header, as in "Picnic Onboarding › Plan A Picnic".
    public static let separator = " \u{203A} "
    /// Header titles longer than this keep the flow play has reached and shorten the front.
    public static let maxTitleLength = 48

    /// The screen Play whole app opens, and the flow whose card it plays in.
    public struct AppEntry: Equatable, Sendable {
        public let flowID: String
        public let boardScreenID: String

        public init(flowID: String, boardScreenID: String) {
            self.flowID = flowID
            self.boardScreenID = boardScreenID
        }
    }

    /// The design flow that lists `key` in its plan, preferring the one that created it.
    public static func owningFlow(of key: String, flows: [StreamFlow], screens: [StreamScreen]) -> StreamFlow? {
        let matches = flows.enumerated().filter { item in
            item.element.kind == .design && item.element.plan.screens.contains { $0.key == key }
        }
        return matches.min { left, right in
            let leftAge = age(of: left.element, screens: screens, index: left.offset)
            let rightAge = age(of: right.element, screens: screens, index: right.offset)
            if leftAge.date != rightAge.date { return leftAge.date < rightAge.date }
            return leftAge.index < rightAge.index
        }?.element
    }

    /// The flow that owns the design screen with this board id ("ds-<id>").
    public static func owningFlow(boardScreenID: String, flows: [StreamFlow], screens: [StreamScreen]) -> StreamFlow? {
        guard let screen = screens.first(where: { ScreenPlayRoute.boardScreenID(for: $0) == boardScreenID }),
              let key = screen.screenKey else { return nil }
        return owningFlow(of: key, flows: flows, screens: screens)
    }

    /// The card's name, then the flow of each screen play has visited, with a run of the same flow
    /// collapsed to one. Long paths keep the flow play is in now.
    public static func headerTitle(
        cardName: String, boardScreenIDs: [String], flows: [StreamFlow], screens: [StreamScreen],
        limit: Int = maxTitleLength
    ) -> String {
        var names = [cardName]
        for id in boardScreenIDs {
            if let flow = owningFlow(boardScreenID: id, flows: flows, screens: screens) {
                names.append(flow.name)
            }
        }
        let title = joined(names, limit: limit)
        return title.isEmpty ? cardName : title
    }

    /// Joins flow names with `separator`. A run of the same name collapses. Past `limit`, leading
    /// names drop off and the front becomes "…".
    public static func joined(_ names: [String], limit: Int = maxTitleLength) -> String {
        var parts: [String] = []
        for name in names {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, parts.last != trimmed else { continue }
            parts.append(trimmed)
        }
        guard !parts.isEmpty else { return "" }
        var dropped = false
        while parts.count > 1, line(parts, dropped: dropped).count > limit {
            parts.removeFirst()
            dropped = true
        }
        var text = line(parts, dropped: dropped)
        if text.count > limit, limit > 1 {
            text = "…" + text.suffix(limit - 1)
        }
        return text
    }

    /// The entry screen of the design flow nobody links into. When several flows qualify, the
    /// oldest one wins. A cycle, where every flow is linked into, falls back to the oldest flow.
    public static func wholeAppEntry(flows: [StreamFlow], screens: [StreamScreen]) -> AppEntry? {
        let design = flows.enumerated().filter { $0.element.kind == .design }
        guard !design.isEmpty else { return nil }
        let unlinked = design.filter { !isLinkedInto($0.element, flows: flows, screens: screens) }
        let pool = unlinked.isEmpty ? design : unlinked
        let ranked = pool.sorted { left, right in
            let leftAge = age(of: left.element, screens: screens, index: left.offset)
            let rightAge = age(of: right.element, screens: screens, index: right.offset)
            if leftAge.date != rightAge.date { return leftAge.date < rightAge.date }
            return leftAge.index < rightAge.index
        }
        for item in ranked {
            if let entry = entryScreen(of: item.element, screens: screens) { return entry }
        }
        return nil
    }

    private static func line(_ parts: [String], dropped: Bool) -> String {
        let body = parts.joined(separator: separator)
        guard dropped else { return body }
        return "…" + separator + body
    }

    private static func entryScreen(of flow: StreamFlow, screens: [StreamScreen]) -> AppEntry? {
        guard let key = flow.plan.screens.first(where: { $0.role == .main })?.key,
              let screen = screens.first(where: { $0.state == .built && $0.screenKey == key }) else { return nil }
        return AppEntry(flowID: flow.id, boardScreenID: ScreenPlayRoute.boardScreenID(for: screen))
    }

    /// True when some other flow's plan, or one of its screens, links to a screen this flow owns.
    private static func isLinkedInto(_ flow: StreamFlow, flows: [StreamFlow], screens: [StreamScreen]) -> Bool {
        let id = flow.id.lowercased()
        for other in flows where other.kind == .design && other.id.lowercased() != id {
            for link in other.plan.links where linkTargets(link.to, ownedBy: id, flows: flows, screens: screens) {
                let from = owningFlow(of: link.from, flows: flows, screens: screens)?.id.lowercased()
                if from != id { return true }
            }
        }
        for screen in screens {
            guard let fromKey = screen.screenKey else { continue }
            let from = owningFlow(of: fromKey, flows: flows, screens: screens)?.id.lowercased()
            guard from != id else { continue }
            for link in screen.links where linkTargets(link.targetKey, ownedBy: id, flows: flows, screens: screens) {
                return true
            }
        }
        return false
    }

    private static func linkTargets(
        _ key: String, ownedBy id: String, flows: [StreamFlow], screens: [StreamScreen]
    ) -> Bool {
        owningFlow(of: key, flows: flows, screens: screens)?.id.lowercased() == id
    }

    /// Earliest createdAt among screens the plan lists. A flow with none sorts after dated flows,
    /// and two undated flows keep the order they were listed in.
    private static func age(of flow: StreamFlow, screens: [StreamScreen], index: Int) -> (date: Date, index: Int) {
        let keys = Set(flow.plan.screens.map(\.key))
        let dates = screens.compactMap { screen -> Date? in
            guard let key = screen.screenKey, keys.contains(key) else { return nil }
            return screen.createdAt
        }
        return (dates.min() ?? .distantFuture, index)
    }
}
