import Foundation

/// A flow Waly planned (design) or read from a site's code (site): its screens in path order and the
/// links between them. The web sends these with the stream; Orion never guesses one.
public struct StreamFlow: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case design, site }
    public enum Status: String, Sendable { case planning, building, ready, failed }

    /// design_flows.id (uuid, lowercased).
    public let id: String
    public let name: String
    public let kind: Kind
    public let status: Status
    /// Site flows only: the Star whose site this is.
    public let starID: String?
    public let plan: FlowPlan

    public init(id: String, name: String, kind: Kind, status: Status, starID: String?, plan: FlowPlan) {
        self.id = id; self.name = name; self.kind = kind; self.status = status; self.starID = starID; self.plan = plan
    }

    /// One row of the stream's `flows`. Nil when it can't be drawn: a bad id, name, kind or status, or a
    /// plan with no main screen.
    static func decode(_ row: [String: Any]) -> StreamFlow? {
        guard let rawID = row["id"] as? String, let uuid = UUID(uuidString: rawID),
              let name = (row["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              (1...120).contains(name.count),
              let kind = (row["kind"] as? String).flatMap(Kind.init(rawValue:)),
              let status = (row["status"] as? String).flatMap(Status.init(rawValue:)),
              let planRow = row["plan"] as? [String: Any],
              let plan = FlowPlan.decode(planRow, kind: kind) else { return nil }
        let starID = (row["starId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return StreamFlow(id: uuid.uuidString.lowercased(), name: name, kind: kind, status: status, starID: starID, plan: plan)
    }
}

/// A flow's plan: its screens (main ones in path order, the first is the start) and its links.
public struct FlowPlan: Equatable, Sendable {
    public enum Role: String, Sendable { case main, side }

    public struct Screen: Equatable, Sendable {
        /// Design: the screen_key. Site: the code route, like "/products/[id]".
        public let key: String
        public let name: String
        public let role: Role
        /// Side screens only: the key of the screen it hangs under.
        public let from: String?
        /// Design only.
        public let purpose: String?
        /// Site only: a real path to open.
        public let samplePath: String?

        public init(key: String, name: String, role: Role, from: String?, purpose: String?, samplePath: String?) {
            self.key = key; self.name = name; self.role = role; self.from = from
            self.purpose = purpose; self.samplePath = samplePath
        }
    }

    public struct Link: Equatable, Sendable {
        public let from: String
        public let to: String
        public let label: String

        public init(from: String, to: String, label: String) {
            self.from = from; self.to = to; self.label = label
        }
    }

    /// What Waly can build in one go.
    public static let maxScreens = 12

    public let screens: [Screen]
    public let links: [Link]
    /// Another flow's screen this one starts on, when it does.
    public let entryFrom: String?
    /// Another flow's screen this one ends on, when it does.
    public let exitTo: String?

    public init(screens: [Screen], links: [Link], entryFrom: String? = nil, exitTo: String? = nil) {
        self.screens = screens; self.links = links; self.entryFrom = entryFrom; self.exitTo = exitTo
    }

    static func decode(_ row: [String: Any], kind: StreamFlow.Kind) -> FlowPlan? {
        var screens: [Screen] = []
        var keys = Set<String>()
        for item in row["screens"] as? [[String: Any]] ?? [] {
            guard screens.count < maxScreens,
                  let key = item["key"] as? String, isValidKey(key, kind: kind), !keys.contains(key),
                  let name = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  (1...120).contains(name.count),
                  let role = (item["role"] as? String).flatMap(Role.init(rawValue:)) else { continue }
            let from = role == .side ? item["from"] as? String : nil
            if role == .side, from == nil || from == key { continue }
            let purpose = (item["purpose"] as? String).map { String($0.prefix(300)) }
            let samplePath = kind == .site ? (item["samplePath"] as? String).flatMap(validPath) : nil
            screens.append(Screen(key: key, name: name, role: role, from: from, purpose: purpose, samplePath: samplePath))
            keys.insert(key)
        }
        // Keep side screens that hang, step by step, under a main screen. Orphans and cycles go.
        var reached = Set(screens.filter { $0.role == .main }.map(\.key))
        guard !reached.isEmpty else { return nil }
        var grew = true
        while grew {
            grew = false
            for screen in screens where screen.role == .side && !reached.contains(screen.key) {
                if let from = screen.from, reached.contains(from) {
                    reached.insert(screen.key)
                    grew = true
                }
            }
        }
        let kept = screens.filter { reached.contains($0.key) }
        let links = (row["links"] as? [[String: Any]] ?? []).compactMap { item -> Link? in
            guard let from = item["from"] as? String, let to = item["to"] as? String,
                  from != to, reached.contains(from), reached.contains(to),
                  let label = (item["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !label.isEmpty, label.utf16.count <= StreamScreenLink.maxLabel else { return nil }
            return Link(from: from, to: to, label: label)
        }
        return FlowPlan(screens: kept, links: links,
                        entryFrom: handOff(row["entryFrom"]), exitTo: handOff(row["exitTo"]))
    }

    /// A screen key, or a flow id, naming where this flow hands off. Anything else is dropped.
    private static func handOff(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              (1...200).contains(text.utf16.count) else { return nil }
        return text
    }

    private static func isValidKey(_ key: String, kind: StreamFlow.Kind) -> Bool {
        switch kind {
        case .design: BoardDocument.isValidScreenID(key)
        case .site: key.hasPrefix("/") && key.utf16.count <= 200
        }
    }

    private static func validPath(_ path: String) -> String? {
        path.hasPrefix("/") && path.utf16.count <= 500 ? path : nil
    }
}
