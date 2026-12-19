import Testing
import WebKit
@testable import Orion

@MainActor
struct WalyScreenCircleTests {
    @Test func resolvesIconToItsButtonAndOriginalSource() async throws {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        _ = try await view.evaluateJavaScript("""
        document.body.innerHTML = '<main><p>Other</p><button style="position:absolute;left:40px;top:60px;width:100px;height:40px" data-orion-src="App.tsx:0:21"><b>Save</b></button></main>'
        """)
        let circle = await WalyCapture.resolve(view, rect: CGRect(x: 35, y: 55, width: 110, height: 50),
                                               files: ["App.tsx": "<button>Save</button>"])
        let hit = try #require(circle.elements.first)
        #expect(circle.elements.count == 1)
        #expect(hit.path == [0, 1])
        #expect(hit.bounds.x == 40)
        #expect(hit.bounds.width == 100)
        #expect(hit.snippet == "<button>Save</button>")
    }
}
