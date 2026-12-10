import OrionAppCore
import Testing
@testable import Orion

struct InspectorNumberRulesTests {
    private let thickness = InspectorNumberRules(range: 1...8, unitsPerPoint: 0.1)
    private let opacity = InspectorNumberRules(range: 0...100, suffix: "%")
    private let position = InspectorNumberRules()

    @Test func clampingKeepsValuesInsideTheRange() {
        #expect(thickness.clamp(0) == 1)
        #expect(thickness.clamp(40) == 8)
        #expect(thickness.clamp(3) == 3)
        #expect(position.clamp(-500) == -500)
    }

    @Test func arrowKeysStepByOneAndShiftByTen() {
        #expect(opacity.stepped(50, up: true, big: false) == 51)
        #expect(opacity.stepped(50, up: false, big: false) == 49)
        #expect(opacity.stepped(50, up: true, big: true) == 60)
        #expect(opacity.stepped(50, up: false, big: true) == 40)
    }

    @Test func steppingStopsAtTheEnds() {
        #expect(opacity.stepped(100, up: true, big: false) == 100)
        #expect(opacity.stepped(95, up: true, big: true) == 100)
        #expect(opacity.stepped(3, up: false, big: true) == 0)
        #expect(thickness.stepped(8, up: true, big: false) == 8)
        #expect(thickness.stepped(1, up: false, big: false) == 1)
    }

    @Test func steppingAWholeNumberFromAFraction() {
        #expect(position.stepped(10.4, up: true, big: false) == 11)
        #expect(position.stepped(-3, up: false, big: true) == -13)
    }

    @Test func aDragMapsPointsToValue() {
        #expect(opacity.scrubbed(from: 50, by: 12, big: false) == 62)
        #expect(opacity.scrubbed(from: 50, by: -12, big: false) == 38)
        #expect(opacity.scrubbed(from: 50, by: 0, big: false) == 50)
        #expect(position.scrubbed(from: 10, by: 7.4, big: false) == 17)
    }

    @Test func aDragIsSlowerWhereTheRangeIsShort() {
        // Ten points of drag per step of thickness.
        #expect(thickness.scrubbed(from: 2, by: 9, big: false) == 3)
        #expect(thickness.scrubbed(from: 2, by: 25, big: false) == 5)
        #expect(thickness.scrubbed(from: 4, by: -35, big: false) == 1)
    }

    @Test func shiftMultipliesADragByTen() {
        #expect(opacity.scrubbed(from: 20, by: 3, big: true) == 50)
        #expect(thickness.scrubbed(from: 1, by: 3, big: true) == 4)
    }

    @Test func aDragIsClampedAndIgnoresNonsense() {
        #expect(opacity.scrubbed(from: 90, by: 500, big: false) == 100)
        #expect(opacity.scrubbed(from: 10, by: -500, big: false) == 0)
        #expect(opacity.scrubbed(from: 70, by: .nan, big: false) == 70)
        #expect(opacity.scrubbed(from: 70, by: .infinity, big: false) == 70)
    }

    @Test func percentTextMapsToTheStoredNumber() {
        #expect(opacity.parse("45") == 45)
        #expect(opacity.parse("45%") == 45)
        #expect(opacity.parse(" 45 % ") == 45)
        #expect(opacity.parse("100%") == 100)
        #expect(opacity.display(45) == "45")
        #expect(opacity.display(44.6) == "45")
        #expect(opacity.clamp(opacity.parse("150%") ?? 0) == 100)
        #expect(opacity.clamp(opacity.parse("-5") ?? 0) == 0)
    }

    @Test func textThatIsNotANumberIsRejected() {
        #expect(opacity.parse("") == nil)
        #expect(opacity.parse("%") == nil)
        #expect(opacity.parse("abc") == nil)
        #expect(opacity.parse("12px") == nil)
        #expect(opacity.parse("nan") == nil)
        #expect(opacity.parse("inf") == nil)
        #expect(position.parse("12%") == nil)
        #expect(position.parse("-12") == -12)
        #expect(position.parse("10.5") == 10.5)
    }

    @Test func theShownNumberIsWholeAndSafe() {
        #expect(position.display(120.4) == "120")
        #expect(position.display(-0.4) == "0")
        #expect(position.display(.nan) == "")
        #expect(position.display(1e300) == "")
    }

    /// A scrub opens one change, applies it live many times, and closes it: undo takes it all back at once.
    @MainActor @Test func aScrubIsOneUndoStep() async throws {
        let rectangle = BoardElement(id: "a", type: "rectangle", fields: ["x": .int(0), "y": .int(0), "width": .int(100), "height": .int(100)])
        let source = FakeBoardSource()
        source.readResult = .ok(revision: 1, document: BoardDocument(elements: [rectangle]))
        let store = BoardStore(roomID: "main", source: source, ids: .counting(now: 1), clock: { 100 })
        await store.open()
        store.select(["a"])
        store.beginChange()
        for radius in [4.0, 9, 16, 20] {
            store.applyLive { BoardEditing.apply(.cornerRadius(radius), to: ["a"], in: &$0, ids: .counting(now: 1)) }
        }
        store.endChange()
        #expect(store.selectedElements.map(BoardCorners.radius(of:)) == [20])
        store.undo()
        #expect(store.selectedElements.map(BoardCorners.radius(of:)) == [0])
        store.redo()
        #expect(store.selectedElements.map(BoardCorners.radius(of:)) == [20])
    }
}
