import Foundation

/// One row of the page tree `pageTree` reports. `path` is the child-index path from the page body.
public struct LayerNode: Decodable, Equatable, Sendable {
    public let path: [Int]
    public let depth: Int
    public let tag: String
    public let label: String
    public let children: Int

    public init(path: [Int], depth: Int, tag: String, label: String, children: Int) {
        self.path = path
        self.depth = depth
        self.tag = tag
        self.label = label
        self.children = children
    }
}

/// Rows for the Layers list. The page is pulled as JSON; collapsing a row hides its descendants.
public enum LayerTree {
    public static func decode(_ json: Any?) -> [LayerNode] {
        guard let json, JSONSerialization.isValidJSONObject(json) else { return [] }
        guard let data = try? JSONSerialization.data(withJSONObject: json) else { return [] }
        return (try? JSONDecoder().decode([LayerNode].self, from: data)) ?? []
    }

    /// The collapsed row stays. Every node under that path is left out.
    public static func visible(_ nodes: [LayerNode], collapsed: Set<[Int]>) -> [LayerNode] {
        nodes.filter { !hidden($0.path, collapsed: collapsed) }
    }

    private static func hidden(_ path: [Int], collapsed: Set<[Int]>) -> Bool {
        path.indices.dropLast().contains { end in
            collapsed.contains(Array(path.prefix(end + 1)))
        }
    }
}
