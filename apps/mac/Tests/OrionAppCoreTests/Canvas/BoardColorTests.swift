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

    /// Excalidraw's dark theme, `invert(93%) hue-rotate(180deg)`: the default ink and the board's white.
    @Test func darkModeMatchesExcalidrawsFilter() {
        let ink = BoardRGBA(r: 30.0 / 255, g: 30.0 / 255, b: 30.0 / 255, a: 1)
        let drawnInk = BoardColor.adapted(ink, dark: true)
        // 0.93 − 0.86 × 30/255 = 0.8288, #d3d3d3.
        #expect(byte(drawnInk.r) == 0xd3 && byte(drawnInk.g) == 0xd3 && byte(drawnInk.b) == 0xd3)
        // White becomes Excalidraw's dark background, #121212.
        let white = BoardColor.adapted(BoardRGBA(r: 1, g: 1, b: 1, a: 1), dark: true)
        #expect(byte(white.r) == 0x12 && byte(white.g) == 0x12 && byte(white.b) == 0x12)
        // Red keeps its hue: invert then rotate back gives a lighter red.
        let red = BoardColor.adapted(BoardRGBA(r: 1, g: 0, b: 0, a: 0.5), dark: true)
        #expect(red.r == 1 && red.g < 0.6 && abs(red.g - red.b) < 1e-9 && red.a == 0.5)
    }

    @Test func lightModeChangesNothing() {
        let colour = BoardRGBA(r: 0.12, g: 0.4, b: 0.9, a: 0.7)
        #expect(BoardColor.adapted(colour, dark: false) == colour)
        #expect(BoardColor.unadapted(colour, dark: false) == colour)
    }

    /// Every stored colour the filter draws without clamping comes back within 1/255.
    @Test func inverseRoundTripsAcrossTheRange() {
        var checked = 0
        let steps = 12
        for ri in 0...steps {
            for gi in 0...steps {
                for bi in 0...steps {
                    let stored = BoardRGBA(r: Double(ri) / Double(steps), g: Double(gi) / Double(steps), b: Double(bi) / Double(steps), a: 1)
                    let drawn = BoardColor.adapted(stored, dark: true)
                    guard inRange(stored) else { continue }
                    let back = BoardColor.unadapted(drawn, dark: true)
                    #expect(distance(back, stored) <= 1.0 / 255, "\(stored) came back as \(back)")
                    checked += 1
                }
            }
        }
        #expect(checked > 300)
    }

    /// Pure white can't be drawn in dark mode. The inverse clamps to the nearest stored colour, black, which
    /// is drawn #ededed, and asking again for #ededed gives black again, so nothing drifts.
    @Test func outOfReachColoursClampAndStayPut() {
        let white = BoardRGBA(r: 1, g: 1, b: 1, a: 1)
        let stored = BoardColor.unadapted(white, dark: true)
        #expect(stored == BoardRGBA(r: 0, g: 0, b: 0, a: 1))
        let drawn = BoardColor.adapted(stored, dark: true)
        #expect(byte(drawn.r) == 0xed && byte(drawn.g) == 0xed && byte(drawn.b) == 0xed)
        #expect(distance(BoardColor.unadapted(drawn, dark: true), stored) <= 1.0 / 255)
    }

    /// Whatever is chosen, choosing again what is then drawn draws the same colour.
    @Test func everyChoiceSettlesAfterOneRoundTrip() {
        let steps = 10
        for ri in 0...steps {
            for gi in 0...steps {
                for bi in 0...steps {
                    let chosen = BoardRGBA(r: Double(ri) / Double(steps), g: Double(gi) / Double(steps), b: Double(bi) / Double(steps), a: 1)
                    let stored = BoardColor.unadapted(chosen, dark: true)
                    for part in [stored.r, stored.g, stored.b] { #expect(part >= 0 && part <= 1) }
                    let drawn = BoardColor.adapted(stored, dark: true)
                    let drawnAgain = BoardColor.adapted(BoardColor.unadapted(drawn, dark: true), dark: true)
                    #expect(distance(drawnAgain, drawn) <= 1.0 / 255, "\(chosen) drifted")
                }
            }
        }
    }

    private func inRange(_ stored: BoardRGBA) -> Bool {
        // The filter before its clamp; inside 0...1 means nothing was cut off.
        let r = -0.574 * stored.r + 1.430 * stored.g + 0.144 * stored.b
        let g = 0.426 * stored.r + 0.430 * stored.g + 0.144 * stored.b
        let b = 0.426 * stored.r + 1.430 * stored.g - 0.856 * stored.b
        return [r, g, b].map { 0.93 - 0.86 * $0 }.allSatisfy { $0 >= 0 && $0 <= 1 }
    }

    private func distance(_ a: BoardRGBA, _ b: BoardRGBA) -> Double {
        max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b))
    }

    private func byte(_ part: Double) -> Int { Int((part * 255).rounded()) }
}
