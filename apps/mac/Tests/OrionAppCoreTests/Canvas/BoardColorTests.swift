import Testing
@testable import OrionAppCore

struct BoardColorTests {
    @Test func parsesHex() {
        #expect(BoardColor.parse("#ff0000") == BoardRGBA(r: 1, g: 0, b: 0, a: 1))
        #expect(BoardColor.parse("#0f0") == BoardRGBA(r: 0, g: 1, b: 0, a: 1))
        #expect(BoardColor.parse("#0000ff80")?.a == 128.0 / 255)
        #expect(BoardColor.parse("transparent") == nil)
        #expect(BoardColor.parse("red") == nil)
    }

    @Test func darkModeLiftsOnlyDarkInk() {
        let ink = BoardRGBA(r: 0.12, g: 0.12, b: 0.12, a: 1)
        #expect(BoardColor.adapted(ink, dark: true) == BoardRGBA(r: 0.976, g: 0.976, b: 0.976, a: 1))
        #expect(BoardColor.adapted(ink, dark: false) == ink)
        let red = BoardRGBA(r: 1, g: 0, b: 0, a: 1)
        #expect(BoardColor.adapted(red, dark: true) == red)
    }
}
