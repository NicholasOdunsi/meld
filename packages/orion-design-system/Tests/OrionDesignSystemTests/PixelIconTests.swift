import Testing
@testable import OrionDesignSystem

@MainActor
struct PixelIconTests {
    @Test func everyIconLightsSomePixelsButNotAll() {
        for icon in OrionIcon.allCases {
            let lit = PixelIcon.pixels(icon).filter { $0 }.count
            #expect(lit > 4, "\(icon) is nearly empty")
            #expect(lit < 16 * 16, "\(icon) is solid")
        }
    }

    @Test func toolbarGlyphsHaveReadableLighterMasks() {
        for icon in [OrionIcon.fileArrowUp, .palette, .globe, .x] {
            let regular = PixelIcon.pixels(icon, weight: .regular).filter { $0 }.count
            let bold = PixelIcon.pixels(icon).filter { $0 }.count
            #expect(regular > 4)
            #expect(regular < bold)
        }
    }

    @Test func xIsMirrorSymmetric() {
        let p = PixelIcon.pixels(.x)
        for row in 0..<16 { for col in 0..<16 { #expect(p[row * 16 + col] == p[row * 16 + (15 - col)]) } }
    }

    @Test func houseRoofIsAtTheTop() {
        let p = PixelIcon.pixels(.house)
        let topHalf = p[0..<128].filter { $0 }.count
        let topRow = p[0..<16].filter { $0 }.count
        #expect(topHalf > 0)
        #expect(topRow <= 4, "the roof's peak is narrow, so the top row must not be wide")
    }
}
