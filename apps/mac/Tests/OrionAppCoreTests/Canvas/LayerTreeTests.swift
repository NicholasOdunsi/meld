import Foundation
import Testing
@testable import OrionAppCore

struct LayerTreeTests {
    @Test func decodesAFoundationArrayAndHidesCollapsedDescendants() throws {
        let data = Data("""
        [
          {"path":[0],"depth":0,"tag":"main","label":"","children":2},
          {"path":[0,0],"depth":1,"tag":"h1","label":"Hi","children":0},
          {"path":[0,1],"depth":1,"tag":"section","label":"Plans","children":1},
          {"path":[0,1,0],"depth":2,"tag":"div","label":"A","children":0}
        ]
        """.utf8)
        let json = try JSONSerialization.jsonObject(with: data)
        #expect(json is NSArray)

        let nodes = LayerTree.decode(json)
        #expect(nodes == [
            LayerNode(path: [0], depth: 0, tag: "main", label: "", children: 2),
            LayerNode(path: [0, 0], depth: 1, tag: "h1", label: "Hi", children: 0),
            LayerNode(path: [0, 1], depth: 1, tag: "section", label: "Plans", children: 1),
            LayerNode(path: [0, 1, 0], depth: 2, tag: "div", label: "A", children: 0),
        ])
        #expect(LayerTree.visible(nodes, collapsed: [[0, 1]]).map(\.path) == [[0], [0, 0], [0, 1]])
    }

    @Test func collapsedPathsHideOnlyDescendants() {
        let nodes = [
            LayerNode(path: [0], depth: 0, tag: "main", label: "", children: 2),
            LayerNode(path: [0, 0], depth: 1, tag: "h1", label: "Hi", children: 0),
            LayerNode(path: [0, 1], depth: 1, tag: "section", label: "Plans", children: 2),
            LayerNode(path: [0, 1, 0], depth: 2, tag: "div", label: "A", children: 1),
            LayerNode(path: [0, 1, 0, 0], depth: 3, tag: "span", label: "B", children: 0),
            LayerNode(path: [0, 2], depth: 1, tag: "p", label: "C", children: 0),
        ]
        #expect(LayerTree.visible(nodes, collapsed: [[0, 1]]).map(\.path) == [[0], [0, 0], [0, 1], [0, 2]])
        #expect(LayerTree.visible(nodes, collapsed: [[0]]).map(\.path) == [[0]])
        #expect(LayerTree.visible(nodes, collapsed: []).map(\.path) == nodes.map(\.path))
    }

    @Test func decodeReturnsEmptyUnlessTheValueIsALayerArray() {
        #expect(LayerTree.decode(nil).isEmpty)
        #expect(LayerTree.decode("[]").isEmpty)
        #expect(LayerTree.decode(["tag": "div"]).isEmpty)
        let missingChildren: [Any] = [["path": [0], "depth": 0, "tag": "div", "label": ""]]
        #expect(LayerTree.decode(missingChildren).isEmpty)
    }
}
