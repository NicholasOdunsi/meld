import Testing
@testable import OrionAppCore

struct CanvasWheelTests {
    private let surfaces: [CanvasPointerUnder] = [.canvas, .screen, .flowCard, .livePage]

    @Test func aPinchAlwaysZoomsTheCanvas() {
        for under in surfaces {
            for playing in [false, true] {
                #expect(CanvasWheel.route(.magnify, command: false, control: false, under: under, playing: playing) == .zoomCanvas)
                #expect(CanvasWheel.route(.magnify, command: true, control: true, under: under, playing: playing) == .zoomCanvas)
            }
        }
    }

    @Test func commandOrControlScrollAlwaysZoomsTheCanvas() {
        for under in surfaces {
            for playing in [false, true] {
                #expect(CanvasWheel.route(.scroll, command: true, control: false, under: under, playing: playing) == .zoomCanvas)
                #expect(CanvasWheel.route(.scroll, command: false, control: true, under: under, playing: playing) == .zoomCanvas)
                #expect(CanvasWheel.route(.scroll, command: true, control: true, under: under, playing: playing) == .zoomCanvas)
            }
        }
    }

    @Test func aPlainScrollPansUnlessThePointerIsOnAPlayingPage() {
        for under in [CanvasPointerUnder.canvas, .screen, .flowCard] {
            for playing in [false, true] {
                #expect(CanvasWheel.route(.scroll, command: false, control: false, under: under, playing: playing) == .panCanvas)
            }
        }
        #expect(CanvasWheel.route(.scroll, command: false, control: false, under: .livePage, playing: false) == .panCanvas)
        #expect(CanvasWheel.route(.scroll, command: false, control: false, under: .livePage, playing: true) == .scrollPage)
    }
}
