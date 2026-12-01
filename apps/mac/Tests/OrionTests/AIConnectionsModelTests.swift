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

    /// Regression for the reviewed Critical bug: `load()`'s own post-save refresh
    /// reassigns `selectedBuildProvider`/`selectedOpenCodeModel` unconditionally.
    /// In the view, a plain `$model.x` binding + `.onChange(of: model.x)` can't
    /// tell a user's pick apart from `load()`'s own write, so a reload that
    /// happened to change `selectedOpenCodeModel` (e.g. because OpenCode is no
    /// longer preferred, so it resets to OpenCode's `defaultModel`) used to fire
    /// a second, spurious `setBuildPreference` call that silently overwrote the
    /// selection the user had just made. The fix drives both Pickers from a
    /// `Binding` whose `set` only runs on a user-driven selection change, so
    /// `AIConnectionsSection` no longer has an `.onChange` to misfire at all.
    ///
    /// This test pins the model-layer half of that guarantee directly (no
    /// SwiftUI involved): `setBuildProvider`'s own reload must never, by
    /// itself, call `setBuildPreference` again, even when it does change
    /// `selectedOpenCodeModel` underneath.
    @Test func settingTheBuildProviderReloadsWithoutCascadingIntoASecondSave() async throws {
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

        // User picks Grok in "Builds use". The PATCH succeeds, and the server's
        // post-save state now prefers grok - so `load()`'s refresh resets
        // `selectedOpenCodeModel` to OpenCode's defaultModel, reproducing
        // exactly the condition that used to trigger a second, spurious save.
        await client.setAIConnectionsResult(.success(connections(
            preferredProvider: "grok", preferredModel: nil,
            openCodeDefaultModel: "default-model", openCodeModels: ["custom-model", "default-model"]
        )))
        await model.setBuildProvider("grok", using: appModel)

        #expect(model.selectedBuildProvider == "grok")
        #expect(model.selectedOpenCodeModel == "default-model") // load() did change it...
        let saved = await client.buildPreferencesSet
        #expect(saved.count == 1) // ...but that change didn't cascade into another save.
        #expect(saved.first?.provider == "grok")
        #expect(saved.first?.model == nil)
    }

    /// Same shape, the other direction: picking an OpenCode model must not,
    /// via its own reload, cascade into a spurious re-save of the build
    /// provider (which happens to already equal "opencode" here, but the
    /// reload's plain assignment must still not be mistaken for a user pick).
    @Test func settingTheOpenCodeModelReloadsWithoutCascadingIntoASecondSave() async throws {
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
}
