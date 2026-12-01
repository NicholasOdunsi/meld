import Observation
import ShelfCore
import SwiftUI

/// Settings' own view of Task 6's `GET/PATCH /api/shelf/ai-connections`:
/// which build providers this Mac is connected to, the OpenRouter key the
/// open-source provider needs, and which provider builds use.
@MainActor
@Observable
final class AIConnectionsModel {
    private(set) var isLoading = true
    private(set) var connections: AIConnections?
    private(set) var loadErrorMessage: String?

    var openRouterKey = ""
    private(set) var keyErrorMessage: String?
    private(set) var isSavingKey = false

    var selectedOpenCodeModel = ""
    var selectedBuildProvider: String?

    private var reloadTask: Task<Void, Never>?

    func load(using appModel: AppModel) async {
        isLoading = true
        loadErrorMessage = nil
        defer { isLoading = false }
        guard let token = appModel.libraryToken() else {
            connections = nil
            return
        }
        do {
            let connections = try await appModel.libraryClient().aiConnections(token: token)
            self.connections = connections
            selectedBuildProvider = connections.preferred?.provider
            if let openCode = connections.providers.first(where: { $0.provider == "opencode" }) {
                selectedOpenCodeModel = connections.preferred?.provider == "opencode"
                    ? (connections.preferred?.model ?? openCode.defaultModel ?? openCode.models.first ?? "")
                    : (openCode.defaultModel ?? openCode.models.first ?? "")
            }
        } catch {
            loadErrorMessage = error.message
        }
    }

    /// Where "Connect" opens: the devices page, flagged to start pairing
    /// this provider.
    func connectURL(provider: String, baseURL: URL) -> URL? {
        guard let connections else { return nil }
        return URL(string: baseURL.absoluteString + connections.devicesUrl + "?connect=\(provider)")
    }

    func saveKey(using appModel: AppModel) async {
        let trimmed = openRouterKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSavingKey = true
        keyErrorMessage = nil
        defer { isSavingKey = false }
        do {
            try await ConnectorKeyHelper().save(trimmed)
            openRouterKey = ""
            scheduleReload(using: appModel)
        } catch {
            keyErrorMessage = String(localized: "Couldn't save the key. Is the Mac app connector running?")
        }
    }

    func clearKey(using appModel: AppModel) async {
        isSavingKey = true
        keyErrorMessage = nil
        defer { isSavingKey = false }
        do {
            try await ConnectorKeyHelper().clear()
            openRouterKey = ""
            scheduleReload(using: appModel)
        } catch {
            keyErrorMessage = String(localized: "Couldn't remove the key. Is the Mac app connector running?")
        }
    }

    /// The connector needs a moment to pick up the new key before Settings
    /// re-asks it for status.
    private func scheduleReload(using appModel: AppModel) {
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await self?.load(using: appModel)
        }
    }

    func setBuildProvider(_ provider: String?, using appModel: AppModel) async {
        guard let token = appModel.libraryToken() else { return }
        let modelID = provider == "opencode" && !selectedOpenCodeModel.isEmpty ? selectedOpenCodeModel : nil
        do {
            try await appModel.libraryClient().setBuildPreference(provider: provider, model: modelID, token: token)
            await load(using: appModel)
        } catch {
            loadErrorMessage = error.message
        }
    }

    func setOpenCodeModel(_ modelID: String, using appModel: AppModel) async {
        guard let token = appModel.libraryToken() else { return }
        do {
            try await appModel.libraryClient().setBuildPreference(provider: "opencode", model: modelID, token: token)
            await load(using: appModel)
        } catch {
            loadErrorMessage = error.message
        }
    }
}

struct AIConnectionsSection: View {
    @Environment(AppModel.self) private var appModel
    @State private var model = AIConnectionsModel()

    // Supplies only the section's rows; `SettingsView` wraps it in
    // `Section("AI connections") { AIConnectionsSection() }`, matching the
    // existing `Section("Waly") { WalyReadAloudToggle() }` pattern used for
    // every other section's content in that Form.
    var body: some View {
        @Bindable var model = model
        Group {
            if model.isLoading {
                ProgressView()
            } else if let loadErrorMessage = model.loadErrorMessage {
                Text(loadErrorMessage).foregroundStyle(.secondary)
            } else if let connections = model.connections, connections.device != nil {
                ForEach(connections.providers, id: \.provider) { provider in
                    providerRow(provider, model: model)
                }
                // A plain `$model.selectedBuildProvider` binding + `.onChange` would also
                // fire when `load()` reassigns the property on its own post-save refresh,
                // re-triggering a save and potentially reverting a different field (see
                // `setOpenCodeModel` below). This binding's `set` only runs when the Picker
                // itself reports a user-driven selection change, so `load()`'s plain
                // property assignment can never cascade into another save.
                Picker("Builds use", selection: Binding(
                    get: { model.selectedBuildProvider },
                    set: { provider in
                        model.selectedBuildProvider = provider
                        Task { await model.setBuildProvider(provider, using: appModel) }
                    }
                )) {
                    Text("Automatic").tag(String?.none)
                    ForEach(connections.providers, id: \.provider) { provider in
                        Text(provider.label).tag(Optional(provider.provider))
                    }
                }
            } else {
                Text("Connect your Mac first.").foregroundStyle(.secondary)
            }
        }
        .task { await model.load(using: appModel) }
    }

    @ViewBuilder
    private func providerRow(_ provider: AIConnections.Provider, model: AIConnectionsModel) -> some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: ShelfDesign.compactSpacing) {
            HStack {
                Text(provider.label)
                Spacer()
                Text(statusText(for: provider)).foregroundStyle(.secondary)
                if provider.state != .connected {
                    Button("Connect") {
                        if let url = model.connectURL(provider: provider.provider, baseURL: appModel.baseURL) {
                            appModel.openInWindow?(url)
                        }
                    }
                    .pointerStyle(.link)
                }
            }
            if provider.provider == "opencode" {
                SecureField("OpenRouter key", text: $model.openRouterKey)
                HStack {
                    Button("Save") { Task { await model.saveKey(using: appModel) } }
                        .disabled(model.openRouterKey.isEmpty || model.isSavingKey)
                    Button("Remove") { Task { await model.clearKey(using: appModel) } }
                        .disabled(model.isSavingKey)
                }
                if let keyErrorMessage = model.keyErrorMessage {
                    Text(keyErrorMessage).foregroundStyle(.secondary)
                }
                if !provider.models.isEmpty {
                    // Same reasoning as "Builds use" above: a Binding whose `set` only
                    // fires on user interaction, not on `load()`'s own reassignment.
                    Picker("Model", selection: Binding(
                        get: { model.selectedOpenCodeModel },
                        set: { modelID in
                            model.selectedOpenCodeModel = modelID
                            Task { await model.setOpenCodeModel(modelID, using: appModel) }
                        }
                    )) {
                        ForEach(provider.models, id: \.self) { modelID in
                            Text(modelID).tag(modelID)
                        }
                    }
                }
            }
        }
    }

    private func statusText(for provider: AIConnections.Provider) -> String {
        switch provider.state {
        case .connected: String(localized: "Connected")
        case .notConnected: String(localized: "Not connected")
        case .needsAttention: provider.detail ?? String(localized: "Needs attention")
        }
    }
}
