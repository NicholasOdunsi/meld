import AppKit

/// Keep the arrow's precise hot spot while the user circles an element.
@MainActor
enum WalyCursor {
    private(set) static var isPushed = false

    static func push() {
        guard !isPushed else { return }
        NSCursor.arrow.push()
        isPushed = true
    }

    static func pop() {
        guard isPushed else { return }
        NSCursor.pop()
        isPushed = false
    }

    static func reassert() {
        if isPushed { NSCursor.arrow.set() }
    }
}
