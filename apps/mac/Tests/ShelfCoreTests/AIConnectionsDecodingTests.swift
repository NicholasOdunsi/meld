import Foundation
import Testing
@testable import ShelfCore

struct AIConnectionsDecodingTests {
    /// A sample of Task 6's `GET /api/shelf/ai-connections` response: a
    /// connected device, a preference, and all four build providers in
    /// `claude, codex, grok, opencode` order.
    static let sampleJSON = """
    {
      "device": {"id":"11111111-1111-1111-8111-111111111111","name":"Studio Mac"},
      "preferred": {"provider":"grok","model":"grok-build"},
      "providers": [
        {"provider":"claude","label":"Claude","state":"connected","detail":null,"models":[],"defaultModel":null},
        {"provider":"codex","label":"Codex","state":"not_connected","detail":null,"models":[],"defaultModel":null},
        {"provider":"grok","label":"Grok","state":"connected","detail":null,"models":["grok-build"],"defaultModel":"grok-build"},
        {"provider":"opencode","label":"Open-source models","state":"needs_attention","detail":"Add your OpenRouter key","models":["openrouter/qwen/qwen3-coder-next","openrouter/moonshotai/kimi-k2.7-code","openrouter/z-ai/glm-5.3","openrouter/deepseek/deepseek-v3.2"],"defaultModel":"openrouter/qwen/qwen3-coder-next"}
      ],
      "devicesUrl": "/22222222-2222-2222-8222-222222222222/settings/devices"
    }
    """

    @Test func decodesTheFullShape() throws {
        let connections = try JSONDecoder().decode(AIConnections.self, from: Data(Self.sampleJSON.utf8))

        #expect(connections.device == AIConnections.Device(id: UUID(uuidString: "11111111-1111-1111-8111-111111111111")!, name: "Studio Mac"))
        #expect(connections.preferred == AIConnections.Preferred(provider: "grok", model: "grok-build"))
        #expect(connections.providers.count == 4)
        #expect(connections.providers.map(\.provider) == ["claude", "codex", "grok", "opencode"])
        #expect(connections.devicesUrl == "/22222222-2222-2222-8222-222222222222/settings/devices")
    }

    @Test func decodesEachProviderState() throws {
        let connections = try JSONDecoder().decode(AIConnections.self, from: Data(Self.sampleJSON.utf8))

        #expect(connections.providers[0].state == .connected)
        #expect(connections.providers[1].state == .notConnected)
        #expect(connections.providers[2].state == .connected)
        #expect(connections.providers[3].state == .needsAttention)
        #expect(connections.providers[3].detail == "Add your OpenRouter key")
        #expect(connections.providers[3].models == [
            "openrouter/qwen/qwen3-coder-next",
            "openrouter/moonshotai/kimi-k2.7-code",
            "openrouter/z-ai/glm-5.3",
            "openrouter/deepseek/deepseek-v3.2",
        ])
    }

    @Test func decodesNoDeviceAndNoPreferenceAsNil() throws {
        let json = """
        {"device":null,"preferred":null,"providers":[],"devicesUrl":"/w/settings/devices"}
        """
        let connections = try JSONDecoder().decode(AIConnections.self, from: Data(json.utf8))

        #expect(connections.device == nil)
        #expect(connections.preferred == nil)
        #expect(connections.providers.isEmpty)
    }

    @Test func roundTripsThroughEncodingAndBackToTheSameValue() throws {
        let original = try JSONDecoder().decode(AIConnections.self, from: Data(Self.sampleJSON.utf8))
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AIConnections.self, from: data)

        #expect(decoded == original)
    }
}
