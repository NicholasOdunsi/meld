import Foundation

/// The plan → act loop. On until the person turns it off, the same way `orion.nativeCanvas` is.
enum WalyAgentFlag {
    static let defaultsKey = "orion.walyAgent"

    /// True when the key was never set. A stored false stays false.
    /// `bool(forKey:)` is false for a missing key, so a missing object is the default.
    static func isOn(defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: defaultsKey) != nil else { return true }
        return defaults.bool(forKey: defaultsKey)
    }
}
