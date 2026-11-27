import Foundation

/// Decides when ⌥ was tapped on its own: pressed and released within 350 ms with no
/// other key, click or modifier in between. Left (58) and right (61) ⌥ both count.
/// Feed it every flagsChanged event; call `interrupt()` on keyDown and mouseDown.
public struct OptionTapDetector: Sendable {
    public static let window: TimeInterval = 0.35
    private static let optionKeys: Set<UInt16> = [58, 61]

    private var pressed: (keyCode: UInt16, at: TimeInterval)?
    /// Set when a press stops being a clean tap; cleared once every ⌥ is released.
    private var spoiled = false

    public init() {}

    public mutating func flagsChanged(keyCode: UInt16, option: Bool, otherModifiers: Bool, at time: TimeInterval) -> Bool {
        guard Self.optionKeys.contains(keyCode) else {
            // Another modifier went down or up.
            spoil(stillHeld: option)
            return false
        }
        if otherModifiers { spoil(stillHeld: option); return false }
        if option {
            if let pressed, pressed.keyCode != keyCode { spoil(stillHeld: true); return false }
            if pressed == nil, !spoiled { pressed = (keyCode, time) }
            return false
        }
        // ⌥ released and no ⌥ left down.
        defer { pressed = nil; spoiled = false }
        guard !spoiled, let pressed, pressed.keyCode == keyCode else { return false }
        return time - pressed.at <= Self.window
    }

    public mutating func interrupt() { spoil(stillHeld: pressed != nil) }

    private mutating func spoil(stillHeld: Bool) {
        pressed = nil
        spoiled = stillHeld
    }
}
