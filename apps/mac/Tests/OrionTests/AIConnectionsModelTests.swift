import Foundation
import ShelfCore
import ShelfTestSupport
import Testing
@testable import Orion

@MainActor
struct AIConnectionsModelTests {
    private let deviceID = UUID()

    private func connections(
        preferredProvider: String?,
        preferredModel: String?,
        openCodeDefaultModel: String,
        openCodeModels: [String]
    ) -> AIConnections {
        AIConnections(
            device: .init(id: deviceID, name: "Test Mac"),
            preferred: preferredProvider.map { .init(provider: $0, model: preferredModel) },
            providers: [
                .init(provider: "claude", label: "Claude", state: .connected, detail: nil, models: [], defaultModel: nil),
                .init(provider: "codex", label: "Codex", state: .connected, detail: nil, models: [], defaultModel: nil),
                .init(provider: "grok", label: "Grok", state: .connected, detail: nil, models: [], defaultModel: nil),
                .init(provider: "opencode", label: "Open source", state: .connected, detail: nil, models: openCodeModels, defaultModel: openCodeDefaultModel),
            ],
            devicesUrl: "/w/settings/devices"
        )
    }

    @Test func selectingGrokSavesWithoutAModelAndReloadsThePreference() async {
        let client = FakeOrionClient()
        let dependencies = TestDependencies(client: client)
        let appModel = dependencies.makeModel()
        let model = AIConnectionsModel()

        // Starting state: OpenCode is preferred, with a model the user chose
        // explicitly (not OpenCode's own default).
        await client.setAIConnectionsResult(.success(connections(
            preferredProvider: "opencode", preferredModel: "custom-model",
            openCodeDefaultModel: "default-model", openCodeModels: ["custom-model", "default-model"]
        )))
        await model.load(using: appModel)
        #expect(model.selectedBuildProvider == "opencode")
        #expect(model.selectedOpenCodeModel == "custom-model")

        // The server now prefers Grok, so the refresh restores OpenCode's default.
        await client.setAIConnectionsResult(.success(connections(
            preferredProvider: "grok", preferredModel: nil,
            openCodeDefaultModel: "default-model", openCodeModels: ["custom-model", "default-model"]
        )))
        await model.setBuildProvider("grok", using: appModel)

        #expect(model.selectedBuildProvider == "grok")
        #expect(model.selectedOpenCodeModel == "default-model")
        let saved = await client.buildPreferencesSet
        #expect(saved.count == 1)
        #expect(saved.first?.provider == "grok")
        #expect(saved.first?.model == nil)
    }

    @Test func selectingAnOpenCodeModelSavesAndReloadsThePreference() async {
        let client = FakeOrionClient()
        let dependencies = TestDependencies(client: client)
        let appModel = dependencies.makeModel()
        let model = AIConnectionsModel()

        await client.setAIConnectionsResult(.success(connections(
            preferredProvider: "opencode", preferredModel: "default-model",
            openCodeDefaultModel: "default-model", openCodeModels: ["custom-model", "default-model"]
        )))
        await model.load(using: appModel)

        await client.setAIConnectionsResult(.success(connections(
            preferredProvider: "opencode", preferredModel: "custom-model",
            openCodeDefaultModel: "default-model", openCodeModels: ["custom-model", "default-model"]
        )))
        await model.setOpenCodeModel("custom-model", using: appModel)

        #expect(model.selectedBuildProvider == "opencode")
        #expect(model.selectedOpenCodeModel == "custom-model")
        let saved = await client.buildPreferencesSet
        #expect(saved.count == 1)
        #expect(saved.first?.provider == "opencode")
        #expect(saved.first?.model == "custom-model")
    }

    @Test func selectingOpenCodeSendsTheDisplayedModel() async {
        let client = FakeOrionClient()
        let appModel = TestDependencies(client: client).makeModel()
        let model = AIConnectionsModel()

        await client.setAIConnectionsResult(.success(connections(
            preferredProvider: "grok", preferredModel: nil,
            openCodeDefaultModel: "default-model", openCodeModels: ["custom-model", "default-model"]
        )))
        await model.load(using: appModel)
        #expect(model.selectedOpenCodeModel == "default-model")

        await model.setBuildProvider("opencode", using: appModel)

        let saved = await client.buildPreferencesSet
        #expect(saved.count == 1)
        #expect(saved.first?.provider == "opencode")
        #expect(saved.first?.model == "default-model")
    }
}
