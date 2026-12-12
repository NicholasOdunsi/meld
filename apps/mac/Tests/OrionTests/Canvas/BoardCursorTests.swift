import AppKit
import OrionAppCore
import Testing
@testable import Orion

/// The board sets its own cursor from the current state. These drive a real BoardEventView in an
/// offscreen window and read the app's current cursor, so a cursor that goes stale shows up here.
@MainActor
struct BoardCursorTests {
    private struct Rig {
        let store: BoardStore
        let interaction: BoardInteraction
        let view: BoardEventView
        let window: NSWindow
        let source: FakeBoardSource
        let pointer: PointerBox
    }

    private final class PointerBox { var point = CGPoint(x: 600, y: 500) }

    private func rig() async throws -> Rig {
        let source = FakeBoardSource()
        source.readResult = .ok(revision: 1, document: try BoardDocument.decode(Data(BoardTestBoard.json.utf8)))
        let store = BoardStore(roomID: "main", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        store.viewSize = CGSize(width: 800, height: 600)
        let interaction = BoardInteraction(store: store)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        let view = BoardEventView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        view.interaction = interaction
        let pointer = PointerBox()
        view.pointer = { pointer.point }
        window.contentView?.addSubview(view)
        window.makeFirstResponder(view)
        NSCursor.pointingHand.set()
        return Rig(store: store, interaction: interaction, view: view, window: window, source: source, pointer: pointer)
    }

    private func mouse(_ type: NSEvent.EventType, _ rig: Rig, at point: CGPoint) -> NSEvent? {
        // The view is flipped; window coordinates are not.
        let inWindow = rig.view.convert(point, to: nil)
        return NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: [], timestamp: 0,
                                  windowNumber: rig.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    private func space(_ type: NSEvent.EventType, _ rig: Rig) -> NSEvent? {
        NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: rig.window.windowNumber,
                         context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)
    }

    @Test func spaceSwitchesTheCursorWithoutTheMouseMoving() async throws {
        let rig = try await rig()
        defer { withExtendedLifetime(rig.source) {} }
        rig.view.refreshCursor()
        #expect(NSCursor.current == NSCursor.arrow)
        rig.view.keyDown(with: try #require(space(.keyDown, rig)))
        #expect(NSCursor.current == NSCursor.openHand)
        rig.view.keyUp(with: try #require(space(.keyUp, rig)))
        #expect(NSCursor.current == NSCursor.arrow)
    }

    @Test func toolChangeShowsItAtOnce() async throws {
        let rig = try await rig()
        defer { withExtendedLifetime(rig.source) {} }
        rig.store.tool = .rectangle
        rig.view.refreshCursor()
        #expect(NSCursor.current == NSCursor.crosshair)
        rig.store.tool = .hand
        rig.view.refreshCursor()
        #expect(NSCursor.current == NSCursor.openHand)
        rig.store.tool = .text
        rig.view.refreshCursor()
        #expect(NSCursor.current == NSCursor.iBeam)
    }

    @Test func handHoverThenPanDragClosesTheHand() async throws {
        let rig = try await rig()
        defer { withExtendedLifetime(rig.source) {} }
        rig.store.tool = .hand
        rig.view.mouseMoved(with: try #require(mouse(.mouseMoved, rig, at: CGPoint(x: 300, y: 300))))
        #expect(NSCursor.current == NSCursor.openHand)
        rig.view.mouseDown(with: try #require(mouse(.leftMouseDown, rig, at: CGPoint(x: 300, y: 300))))
        #expect(NSCursor.current == NSCursor.closedHand)
        rig.view.mouseDragged(with: try #require(mouse(.leftMouseDragged, rig, at: CGPoint(x: 340, y: 320))))
        #expect(NSCursor.current == NSCursor.closedHand)
        rig.view.mouseUp(with: try #require(mouse(.leftMouseUp, rig, at: CGPoint(x: 340, y: 320))))
        #expect(NSCursor.current == NSCursor.openHand)
    }

    @Test func hoveringAHandleShowsItsResizeCursorAndLeavingTakesItAway() async throws {
        let rig = try await rig()
        defer { withExtendedLifetime(rig.source) {} }
        rig.store.select(["a"])
        // "a" is x 10…110, y 10…110, so its bottom-right handle is at 114, 114.
        rig.view.mouseMoved(with: try #require(mouse(.mouseMoved, rig, at: CGPoint(x: 114, y: 114))))
        #expect(NSCursor.current == BoardInteraction.resizeCursor(.bottomRight))
        rig.view.mouseMoved(with: try #require(mouse(.mouseMoved, rig, at: CGPoint(x: 400, y: 400))))
        #expect(NSCursor.current == NSCursor.arrow)
    }

    @Test func resizeDragKeepsItsCursorWhenThePointerLeavesTheHandle() async throws {
        let rig = try await rig()
        defer { withExtendedLifetime(rig.source) {} }
        rig.store.select(["a"])
        rig.view.mouseDown(with: try #require(mouse(.leftMouseDown, rig, at: CGPoint(x: 114, y: 114))))
        #expect(NSCursor.current == BoardInteraction.resizeCursor(.bottomRight))
        rig.view.mouseDragged(with: try #require(mouse(.leftMouseDragged, rig, at: CGPoint(x: 500, y: 450))))
        #expect(NSCursor.current == BoardInteraction.resizeCursor(.bottomRight))
        rig.view.mouseUp(with: try #require(mouse(.leftMouseUp, rig, at: CGPoint(x: 500, y: 450))))
        // The element now ends where the pointer let go, so its handle is under the pointer again.
        #expect(NSCursor.current == BoardInteraction.resizeCursor(.bottomRight))
        rig.view.mouseMoved(with: try #require(mouse(.mouseMoved, rig, at: CGPoint(x: 700, y: 100))))
        #expect(NSCursor.current == NSCursor.arrow)
    }

    @Test func movingAnElementKeepsAClosedHandForTheDrag() async throws {
        let rig = try await rig()
        defer { withExtendedLifetime(rig.source) {} }
        rig.view.mouseDown(with: try #require(mouse(.leftMouseDown, rig, at: CGPoint(x: 50, y: 50))))
        #expect(NSCursor.current == NSCursor.closedHand)
        rig.view.mouseDragged(with: try #require(mouse(.leftMouseDragged, rig, at: CGPoint(x: 700, y: 550))))
        #expect(NSCursor.current == NSCursor.closedHand)
        rig.view.mouseUp(with: try #require(mouse(.leftMouseUp, rig, at: CGPoint(x: 700, y: 550))))
        #expect(NSCursor.current == NSCursor.arrow)
    }

    @Test func handlesFollowTheCameraWithoutTheMouseMoving() async throws {
        let rig = try await rig()
        defer { withExtendedLifetime(rig.source) {} }
        rig.store.select(["a"])
        rig.pointer.point = CGPoint(x: 114, y: 114)
        rig.view.refreshCursor()
        #expect(NSCursor.current == BoardInteraction.resizeCursor(.bottomRight))
        rig.store.camera.pan(by: CGSize(width: 200, height: 0))
        rig.view.refreshCursor()
        #expect(NSCursor.current == NSCursor.arrow)
    }

    @Test func losingFocusLetsGoOfSpace() async throws {
        let rig = try await rig()
        defer { withExtendedLifetime(rig.source) {} }
        rig.view.keyDown(with: try #require(space(.keyDown, rig)))
        #expect(rig.interaction.spaceHeld)
        rig.window.makeFirstResponder(nil)
        #expect(!rig.interaction.spaceHeld)
    }

    @Test func handleZonesOnlyExistForTheSelectToolWithASelection() async throws {
        let rig = try await rig()
        defer { withExtendedLifetime(rig.source) {} }
        #expect(rig.interaction.handleZones().isEmpty)
        rig.store.select(["a"])
        #expect(rig.interaction.handleZones().count == 8)
        #expect(rig.interaction.handleZones().contains { $0.contains(CGPoint(x: 114, y: 114)) })
        rig.store.tool = .hand
        #expect(rig.interaction.handleZones().isEmpty)
    }
}
