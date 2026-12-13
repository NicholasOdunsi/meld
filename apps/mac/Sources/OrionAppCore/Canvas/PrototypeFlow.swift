import Foundation

/// A flow as the Canvas draws it: its main path, the side screens under it, and the arrows between them.
public struct PrototypeFlow: Equatable, Sendable {
    public struct Node: Equatable, Sendable {
        public let key: String
        public let name: String
        /// Design: the built StreamScreen id; nil until built, and for site flows.
        public let screenID: String?
        /// Site: the path to open.
        public let samplePath: String?

        public init(key: String, name: String, screenID: String?, samplePath: String?) {
            self.key = key; self.name = name; self.screenID = screenID; self.samplePath = samplePath
        }
    }

    public struct SideNode: Equatable, Sendable {
        public let node: Node
        /// The key of the main or side node it hangs under.
        public let from: String

        public init(node: Node, from: String) {
            self.node = node; self.from = from
        }
    }

    public struct Edge: Equatable, Sendable {
        public let from: String
        public let to: String
        public let label: String
        /// True when `to` is a side node.
        public let isSide: Bool

        public init(from: String, to: String, label: String, isSide: Bool) {
            self.from = from; self.to = to; self.label = label; self.isSide = isSide
        }
    }

    public let id: String
    public let name: String
    public let kind: StreamFlow.Kind
    public let main: [Node]
    public let side: [SideNode]
    public let edges: [Edge]

    public init(id: String, name: String, kind: StreamFlow.Kind, main: [Node], side: [SideNode], edges: [Edge]) {
        self.id = id; self.name = name; self.kind = kind; self.main = main; self.side = side; self.edges = edges
    }

    /// Design edges come from the built screens' own links into the flow, so lines can't drift from the
    /// buttons. The plan's links stand in only for a screen that isn't built yet. Site edges come from the
    /// plan. A repeated (from, to) pair keeps its first label. In a ready design flow, a plan screen with
    /// no built screen was deleted, so it drops out with anything hanging under it.
    public static func make(flow: StreamFlow, screens: [StreamScreen]) -> PrototypeFlow {
        var built: [String: StreamScreen] = [:]
        if flow.kind == .design {
            for screen in screens where screen.state == .built {
                if let key = screen.screenKey, built[key] == nil { built[key] = screen }
            }
        }
        let dropsUnbuilt = flow.kind == .design && flow.status == .ready
        func node(_ screen: FlowPlan.Screen) -> Node {
            let match = built[screen.key]
            let builtName = match?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Node(key: screen.key, name: builtName.isEmpty ? screen.name : builtName,
                        screenID: match?.id, samplePath: screen.samplePath)
        }

        var kept = Set<String>()
        var main: [Node] = []
        for screen in flow.plan.screens where screen.role == .main {
            let item = node(screen)
            if dropsUnbuilt && item.screenID == nil { continue }
            main.append(item)
            kept.insert(item.key)
        }
        var side: [SideNode] = []
        var pending = flow.plan.screens.filter { $0.role == .side }
        var grew = true
        while grew {
            grew = false
            for screen in pending {
                guard let from = screen.from, kept.contains(from) else { continue }
                pending.removeAll { $0.key == screen.key }
                grew = true
                let item = node(screen)
                if dropsUnbuilt && item.screenID == nil { continue }
                side.append(SideNode(node: item, from: from))
                kept.insert(item.key)
            }
        }

        let sideKeys = Set(side.map(\.node.key))
        var edges: [Edge] = []
        var seen = Set<String>()
        func add(_ from: String, _ to: String, _ label: String) {
            guard from != to, kept.contains(from), kept.contains(to),
                  seen.insert(from + "\u{0}" + to).inserted else { return }
            edges.append(Edge(from: from, to: to, label: label, isSide: sideKeys.contains(to)))
        }
        switch flow.kind {
        case .design:
            for item in main + side.map(\.node) {
                if let id = item.screenID, let screen = screens.first(where: { $0.id == id }) {
                    for link in screen.links { add(item.key, link.targetKey, link.label) }
                } else {
                    for link in flow.plan.links where link.from == item.key { add(link.from, link.to, link.label) }
                }
            }
        case .site:
            for link in flow.plan.links { add(link.from, link.to, link.label) }
        }
        return PrototypeFlow(id: flow.id, name: flow.name, kind: flow.kind, main: main, side: side, edges: edges)
    }
}

public extension PrototypeFlow {
    /// The first main screen.
    var start: Node? { main.first }
    /// Main nodes, then side nodes.
    var nodes: [Node] { main + side.map(\.node) }
    var screenCount: Int { main.count + side.count }

    /// The node with this key, or the start when the key is nil or no longer in the flow.
    func node(key: String?) -> Node? {
        if let key, let found = nodes.first(where: { $0.key == key }) { return found }
        return start
    }

    /// The side nodes hanging directly under `key`.
    func sides(of key: String) -> [Node] {
        side.filter { $0.from == key }.map(\.node)
    }

    /// A built design node's id on the board ("ds-<id>").
    static func boardScreenID(for node: Node) -> String? {
        node.screenID.map { "ds-" + $0.lowercased() }
    }
}
