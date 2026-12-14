import Foundation
import Testing
@testable import Orion

struct WalyAgentFlagTests {
    @Test func defaultsOnAndAStoredFalseStaysOff() {
        let name = "orion.walyAgent.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else {
            Issue.record("The test defaults could not be opened")
            return
        }
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(WalyAgentFlag.isOn(defaults: defaults))
        defaults.set(false, forKey: WalyAgentFlag.defaultsKey)
        #expect(!WalyAgentFlag.isOn(defaults: defaults))
        defaults.set(true, forKey: WalyAgentFlag.defaultsKey)
        #expect(WalyAgentFlag.isOn(defaults: defaults))
    }
}
