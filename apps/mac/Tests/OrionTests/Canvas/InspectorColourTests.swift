import Testing
@testable import Orion

struct InspectorColourTests {
    private func close(_ a: Double, _ b: Double, _ tolerance: Double = 0.0001) -> Bool { abs(a - b) <= tolerance }

    // MARK: Typed hex

    @Test func typedHexWithOrWithoutHash() {
        let red = PickerRGBA(red: 1, green: 0, blue: 0)
        #expect(InspectorColour.parseTyped("#ff0000") == red)
        #expect(InspectorColour.parseTyped("FF0000") == red)
        #expect(InspectorColour.parseTyped("  #Ff0000 ") == red)
        #expect(InspectorColour.parseTyped("f00") == red)
    }

    @Test func typedHexRejectsAnythingElse() {
        #expect(InspectorColour.parseTyped("") == nil)
        #expect(InspectorColour.parseTyped("#") == nil)
        #expect(InspectorColour.parseTyped("ff00") == nil)
        #expect(InspectorColour.parseTyped("ff00001") == nil)
        #expect(InspectorColour.parseTyped("gg0000") == nil)
        #expect(InspectorColour.parseTyped("ff0000ff") == nil)
        #expect(InspectorColour.parseTyped("red") == nil)
        #expect(InspectorColour.parseTyped("##ff0000") == nil)
    }

    // MARK: Stored hex

    @Test func storedHexReadsAlpha() {
        let colour = InspectorColour.parseStored("#3b82f680")
        #expect(colour.map { close($0.red, 0x3b / 255) } == true)
        #expect(colour.map { close($0.blue, 0xf6 / 255) } == true)
        #expect(colour.map { close($0.alpha, 0x80 / 255) } == true)
        #expect(InspectorColour.parseStored("#1e1e1e")?.alpha == 1)
    }

    @Test func storedHexNeedsHashAndKnownLength() {
        #expect(InspectorColour.parseStored("transparent") == nil)
        #expect(InspectorColour.parseStored(nil) == nil)
        #expect(InspectorColour.parseStored("ff0000") == nil)
        #expect(InspectorColour.parseStored("#ff00000") == nil)
    }

    // MARK: Formatting

    @Test func formatsLowercaseSixDigits() {
        #expect(InspectorColour.hex(PickerRGBA(red: 1, green: 90 / 255, blue: 54 / 255)) == "#ff5a36")
        #expect(InspectorColour.hex(PickerRGBA(red: 0, green: 0, blue: 0)) == "#000000")
        #expect(InspectorColour.digits(PickerRGBA(red: 0.0588, green: 1, blue: 0)) == "0FFF00")
    }

    @Test func alphaIsWrittenOnlyWhenAskedAndNotOpaque() {
        let half = PickerRGBA(red: 1, green: 1, blue: 1, alpha: 0.5)
        #expect(InspectorColour.hex(half) == "#ffffff")
        #expect(InspectorColour.hex(half, withAlpha: true) == "#ffffff80")
        #expect(InspectorColour.hex(PickerRGBA(red: 1, green: 1, blue: 1, alpha: 1), withAlpha: true) == "#ffffff")
        #expect(InspectorColour.hex(PickerRGBA(red: 0, green: 0, blue: 0, alpha: 0), withAlpha: true) == "#00000000")
    }

    @Test func formatClampsOutOfRangeParts() {
        #expect(InspectorColour.hex(PickerRGBA(red: 2, green: -1, blue: .nan)) == "#ff0000")
    }

    @Test func hexRoundTrips() {
        for hex in BoardPalette.swatches + ["#000000", "#ffffff", "#0a0b0c", "#12345678"] {
            let parsed = InspectorColour.parseStored(hex)
            #expect(parsed.map { InspectorColour.hex($0, withAlpha: true) } == hex)
        }
    }

    @Test func percentages() {
        #expect(InspectorColour.percent(0.5) == 50)
        #expect(InspectorColour.percent(0x80 / 255) == 50)
        #expect(InspectorColour.parsePercent("40") == 0.4)
        #expect(InspectorColour.parsePercent(" 40 % ") == 0.4)
        #expect(InspectorColour.parsePercent("101") == nil)
        #expect(InspectorColour.parsePercent("-1") == nil)
        #expect(InspectorColour.parsePercent("half") == nil)
    }

    // MARK: HSB

    @Test func primariesToHSB() {
        #expect(InspectorColour.hsb(from: PickerRGBA(red: 1, green: 0, blue: 0)) == PickerHSB(hue: 0, saturation: 1, brightness: 1))
        let green = InspectorColour.hsb(from: PickerRGBA(red: 0, green: 1, blue: 0))
        #expect(close(green.hue, 1.0 / 3))
        let blue = InspectorColour.hsb(from: PickerRGBA(red: 0, green: 0, blue: 1))
        #expect(close(blue.hue, 2.0 / 3))
        let magenta = InspectorColour.hsb(from: PickerRGBA(red: 1, green: 0, blue: 1))
        #expect(close(magenta.hue, 5.0 / 6))
    }

    @Test func greysHaveNoSaturation() {
        let grey = InspectorColour.hsb(from: PickerRGBA(red: 0.5, green: 0.5, blue: 0.5))
        #expect(grey == PickerHSB(hue: 0, saturation: 0, brightness: 0.5))
        #expect(InspectorColour.hsb(from: PickerRGBA(red: 0, green: 0, blue: 0)) == PickerHSB(hue: 0, saturation: 0, brightness: 0))
    }

    @Test func hsbToRGBAtEachSector() {
        let cases: [(Double, String)] = [
            (0, "#ff0000"), (1.0 / 6, "#ffff00"), (2.0 / 6, "#00ff00"),
            (3.0 / 6, "#00ffff"), (4.0 / 6, "#0000ff"), (5.0 / 6, "#ff00ff"), (1, "#ff0000"),
        ]
        for (hue, hex) in cases {
            #expect(InspectorColour.hex(InspectorColour.rgb(from: PickerHSB(hue: hue, saturation: 1, brightness: 1))) == hex)
        }
        #expect(InspectorColour.hex(InspectorColour.rgb(from: PickerHSB(hue: 0.3, saturation: 0, brightness: 1))) == "#ffffff")
        #expect(InspectorColour.hex(InspectorColour.rgb(from: PickerHSB(hue: 0.3, saturation: 1, brightness: 0))) == "#000000")
    }

    @Test func rgbToHSBAndBack() {
        for hex in BoardPalette.swatches + ["#ff5a36", "#0a0b0c", "#7f7f7f", "#123456"] {
            guard let colour = InspectorColour.parseStored(hex) else {
                Issue.record("\(hex) did not parse")
                continue
            }
            let back = InspectorColour.rgb(from: InspectorColour.hsb(from: colour))
            #expect(InspectorColour.hex(back) == hex)
        }
    }

    @Test func rgbKeepsTheAlphaItIsGiven() {
        #expect(InspectorColour.rgb(from: PickerHSB(hue: 0, saturation: 1, brightness: 1), alpha: 0.25).alpha == 0.25)
        #expect(InspectorColour.rgb(from: PickerHSB(hue: 0, saturation: 1, brightness: 1), alpha: 3).alpha == 1)
    }

    // MARK: Dock

    @Test func dockPrefersPreviewEditThenTweakThenShape() {
        #expect(InspectorDockContent.choose(previewEditing: true, liveScreen: true, shapeControls: true) == .previewEdit)
        #expect(InspectorDockContent.choose(previewEditing: false, liveScreen: true, shapeControls: true) == .tweak)
        #expect(InspectorDockContent.choose(previewEditing: false, liveScreen: false, shapeControls: true) == .shape)
        #expect(InspectorDockContent.choose(previewEditing: false, liveScreen: false, shapeControls: false) == nil)
        #expect(InspectorDockContent.wantsTweak(awake: true, usingIt: false))
        #expect(InspectorDockContent.wantsTweak(awake: true, usingIt: true) == false)
        #expect(InspectorDockContent.wantsTweak(awake: false, usingIt: false) == false)
    }

    // MARK: Board colours as drawn

    @Test func boardColoursShowAsDrawnInDarkMode() throws {
        let dark = ColourDisplay.board(dark: true)
        // The default stroke, #1e1e1e, is drawn light grey on the dark board.
        let shown = try #require(dark.shown(storedValue: "#1e1e1e"))
        #expect(InspectorColour.digits(shown) == "D3D3D3")
        // Choosing what is shown stores the original colour.
        #expect(dark.storedHex(forShown: shown, withAlpha: true) == "#1e1e1e")
        let typed = try #require(InspectorColour.parseTyped("D3D3D3"))
        #expect(dark.storedHex(forShown: typed, withAlpha: false) == "#1e1e1e")
        // Alpha is kept.
        let faded = try #require(dark.shown(storedValue: "#1e1e1e80"))
        #expect(dark.storedHex(forShown: faded, withAlpha: true) == "#1e1e1e80")
    }

    @Test func lightModeAndOtherFieldsShowWhatIsStored() throws {
        for display in [ColourDisplay.board(dark: false), .asStored] {
            let red = try #require(InspectorColour.parseStored("#ef4444"))
            #expect(display.shown(red) == red)
            #expect(display.storedHex(forShown: red, withAlpha: false) == "#ef4444")
        }
    }

    /// Every preset, picked as it is shown, stores itself.
    @Test func presetsRoundTripAsShown() throws {
        let dark = ColourDisplay.board(dark: true)
        for preset in BoardPalette.swatches {
            let shown = try #require(dark.shown(storedValue: preset))
            let typed = try #require(InspectorColour.parseTyped(InspectorColour.digits(shown)))
            let stored = dark.storedHex(forShown: typed, withAlpha: false)
            let again = try #require(dark.shown(storedValue: stored))
            #expect(InspectorColour.digits(again) == InspectorColour.digits(shown), "\(preset) came back as \(stored)")
        }
    }

    /// White can't be drawn on the dark board. Choosing it stores the nearest colour, and choosing what is
    /// then shown stores the same colour again, so the field doesn't drift.
    @Test func unreachableWhiteSettles() throws {
        let dark = ColourDisplay.board(dark: true)
        let white = PickerRGBA(red: 1, green: 1, blue: 1)
        let stored = dark.storedHex(forShown: white, withAlpha: false)
        let shown = try #require(dark.shown(storedValue: stored))
        #expect(shown.red > 0.9 && shown.green > 0.9 && shown.blue > 0.9)
        let typed = try #require(InspectorColour.parseTyped(InspectorColour.digits(shown)))
        let storedAgain = dark.storedHex(forShown: typed, withAlpha: false)
        let shownAgain = try #require(dark.shown(storedValue: storedAgain))
        #expect(InspectorColour.digits(shownAgain) == InspectorColour.digits(shown))
    }
}
