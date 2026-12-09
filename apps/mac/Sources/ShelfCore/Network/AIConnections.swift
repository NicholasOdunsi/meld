import Foundation

/// Mirrors `AIConnectionsResponse` from `@meld/contracts` (Task 6's
/// `GET /api/shelf/ai-connections`): the device that owns the build
/// preference (if any), the preference itself, and one row per build
/// provider, always in `claude, codex, grok, opencode` order.
public struct AIConnections: Codable, Sendable, Equatable {
    public struct Device: Codable, Sendable, Equatable {
        public let id: UUID
        public let name: String

        public init(id: UUID, name: String) {
            self.id = id
            self.name = name
        }
    }

    public struct Preferred: Codable, Sendable, Equatable {
        public let provider: String
        public let model: String?

        public init(provider: String, model: String?) {
            self.provider = provider
            self.model = model
        }
    }

    /// `connected` = installed + authenticated + supported. `not_connected` =
    /// no connection at all. `needs_attention` = installed but needs the
    /// owner to do something; `detail` names the fix.
    public enum State: String, Codable, Sendable, Equatable {
        case connected
        case notConnected = "not_connected"
        case needsAttention = "needs_attention"
    }

    public struct Provider: Codable, Sendable, Equatable {
        public let provider: String
        public let label: String
        public let state: State
        public let detail: String?
        public let models: [String]
        public let defaultModel: String?

        public init(provider: String, label: String, state: State, detail: String?, models: [String], defaultModel: String?) {
            self.provider = provider
            self.label = label
            self.state = state
            self.detail = detail
            self.models = models
            self.defaultModel = defaultModel
        }
    }

    public let device: Device?
    public let preferred: Preferred?
    public let providers: [Provider]
    public let devicesUrl: String

    public init(device: Device?, preferred: Preferred?, providers: [Provider], devicesUrl: String) {
        self.device = device
        self.preferred = preferred
        self.providers = providers
        self.devicesUrl = devicesUrl
    }
}
