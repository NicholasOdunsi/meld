import Foundation
import Testing
@testable import Orion

struct ConnectorUpdateTests {
    actor Runner: ConnectorKeyHelper.ProcessRunning {
        var calls: [[String]] = []
        func run(executable: URL, arguments: [String], stdin: Data) async -> Int32? {
            calls.append([executable.path] + arguments)
            return calls.count == 1 ? 1 : 0
        }
    }

    @Test func updatesOnlyPairedInstallationsRetriesFailureAndAvoidsRedundantRestarts() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let bundle = root.appending(path: "Connector")
        let current = root.appending(path: "connector/current")
        let runner = Runner()
        let updater = ConnectorUpdate(root: root, runner: runner)
        try files.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: bundle.appending(path: "agent.mjs"))
        try Data("cli".utf8).write(to: bundle.appending(path: "cli.mjs"))
        try await updater.install(from: bundle, build: 2)
        #expect(!files.fileExists(atPath: current.path))
        #expect(await runner.calls.isEmpty)

        try files.createDirectory(at: current, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appending(path: "config.json"))
        let agent = current.appending(path: "agent.mjs")
        try Data("old".utf8).write(to: agent)
        await #expect(throws: ConnectorUpdate.Failure.self) {
            try await updater.install(from: bundle, build: 2)
        }
        #expect(try Data(contentsOf: agent) == Data("old".utf8))
        #expect(!files.fileExists(atPath: current.appending(path: "cli.mjs").path))

        try await updater.install(from: bundle, build: 2)
        try await updater.install(from: bundle, build: 2)
        try Data("older".utf8).write(to: bundle.appending(path: "agent.mjs"))
        try await updater.install(from: bundle, build: 1)
        #expect(try Data(contentsOf: agent) == Data("new".utf8))
        #expect(try Data(contentsOf: current.appending(path: "cli.mjs")) == Data("cli".utf8))
        let restart = ["/bin/launchctl", "kickstart", "-k", "gui/\(getuid())/com.meld.agent"]
        #expect(await runner.calls == [restart, restart])
    }
}
