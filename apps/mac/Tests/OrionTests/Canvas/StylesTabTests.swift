import SwiftUI
import Testing
@testable import Orion

@MainActor
struct StylesTabTests {
    @Test func addingAndRemovingAChipBecomesOneSetClassesAfterThePause() async {
        #expect(ClassEditBuffer.pause == .milliseconds(400))
        let log = ClassSendLog()
        let buffer = ClassEditBuffer(classes: ["card"], pause: .milliseconds(80)) { log.batches.append($0) }
        buffer.remove(at: 0)
        buffer.add("grid gap-4")
        #expect(log.batches.isEmpty)
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while log.batches.isEmpty, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(log.batches == [["grid", "gap-4"]])
        try? await Task.sleep(for: .milliseconds(200))
        #expect(log.batches.count == 1)
    }

    @Test func routeSubstitutionReplacesTheIdAndLeavesTheRestOfThePath() throws {
        #expect(PageRoute.fill("/users/:id/posts", [":id": "42"]) == "/users/42/posts")
        #expect(PageRoute.fill("/a/:id/b/:name", [":id": "1"]) == "/a/1/b/:name")
        #expect(PageRoute.fill("/docs/*", ["*": "guide/start"]) == "/docs/guide/start")
        #expect(PageRoute.promptTitle(":id") == "Value for :id")
        #expect(PageRoute.promptTitle("*") == "Value for *")
        let base = try #require(URL(string: "http://127.0.0.1:4173/current?x=1#y"))
        let url = try #require(PageRoute.url(base: base, route: PageRoute.fill("/users/:id/posts", [":id": "42"])))
        #expect(url.absoluteString == "http://127.0.0.1:4173/users/42/posts")
    }

    @Test func styleAndBrandCopyMatchesThePanel() {
        #expect(StyleNotice.message(for: "not-literal") == "These classes are worked out by code (for example with cn()), so edit them in Code or describe the change.")
        #expect(StyleNotice.message(for: "no-tailwind") == "This app doesn't use Tailwind.")
        #expect(BrandCopy.empty == "No brand colours found. Orion looks in globals.css or index.css.")
        #expect(BrandCopy.other == "Other values")
        #expect(BrandToken(name: "--color (dark)", value: "#000000", kind: "colour", file: "app/globals.css").property == "--color")
    }

    @Test func aPickedColourBecomesLowercaseHex() {
        let colour = Color(.sRGB, red: 1, green: 0.5, blue: 0, opacity: 1)
        #expect(BrandColour.hex(from: colour) == "#ff8000")
        #expect(BrandColour.normalized("#abc") == "#aabbcc")
    }
}

@MainActor
private final class ClassSendLog {
    var batches: [[String]] = []
}
