import Foundation
import Testing
@testable import Orion

struct ConnectorKeyHelperTests {
    /// Records every call instead of launching a real process, so these
    /// tests never touch the connector actually installed on this Mac.
    final actor RecordingRunner: ConnectorKeyHelper.ProcessRunning {
        private(set) var calls: [(executable: URL, arguments: [String], stdin: Data)] = []
        var statusToReturn: Int32? = 0

        func run(executable: URL, arguments: [String], stdin: Data) async -> Int32? {
            calls.append((executable, arguments, stdin))
            return statusToReturn
        }
    }

    private let root = URL(fileURLWithPath: "/tmp/orion-connector-key-helper-test", isDirectory: true)

    @Test func commandPointsAtTheRuntimeNodeAndTheConnectorCLI() {
        let (executable, arguments) = ConnectorKeyHelper.command(root: root)

        #expect(executable == root.appending(path: "runtime/current/bin/node"))
        #expect(arguments == [root.appending(path: "connector/current/cli.mjs").path])
    }

    @Test func commandUsesThePairingNodeUntilTheManagedRuntimeExists() throws {
        let files = FileManager.default
        let library = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: library) }
        let root = library.appending(path: "Application Support/Meld")
        let agents = library.appending(path: "LaunchAgents")
        try files.createDirectory(at: agents, withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["ProgramArguments": ["/bin/sh", root.appending(path: "connector/current/agent.mjs").path]],
            format: .xml,
            options: 0
        )
        try plist.write(to: agents.appending(path: "com.meld.agent.plist"))

        #expect(ConnectorKeyHelper.command(root: root).executable.path == "/bin/sh")

        let managedNode = root.appending(path: "runtime/current/bin/node")
        try files.createDirectory(at: managedNode.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.createSymbolicLink(at: managedNode, withDestinationURL: URL(fileURLWithPath: "/bin/sh"))
        #expect(ConnectorKeyHelper.command(root: root).executable.path == managedNode.path)
    }

    @Test func saveRunsKeySetWithTheKeyOnStdinAndNeverInArguments() async throws {
        let runner = RecordingRunner()
        let helper = ConnectorKeyHelper(root: root, runner: runner)

        try await helper.save("sk-or-secret-value")

        let calls = await runner.calls
        #expect(calls.count == 1)
        let call = calls[0]
        #expect(call.executable == root.appending(path: "runtime/current/bin/node"))
        #expect(call.arguments == [root.appending(path: "connector/current/cli.mjs").path, "key", "set", "openrouter"])
        #expect(String(decoding: call.stdin, as: UTF8.self) == "sk-or-secret-value")
        for argument in call.arguments {
            #expect(!argument.contains("sk-or-secret-value"))
        }
    }

    @Test func clearRunsKeyClear() async throws {
        let runner = RecordingRunner()
        let helper = ConnectorKeyHelper(root: root, runner: runner)

        try await helper.clear()

        let calls = await runner.calls
        #expect(calls.count == 1)
        #expect(calls[0].arguments == [root.appending(path: "connector/current/cli.mjs").path, "key", "clear", "openrouter"])
    }

    @Test func aNonZeroExitThrows() async {
        let runner = RecordingRunner()
        await runner.setStatus(1)
        let helper = ConnectorKeyHelper(root: root, runner: runner)

        await #expect(throws: ConnectorKeyHelper.Failed()) {
            try await helper.save("sk-or-x")
        }
    }

    @Test func aFailedLaunchThrows() async {
        let runner = RecordingRunner()
        await runner.setStatus(nil)
        let helper = ConnectorKeyHelper(root: root, runner: runner)

        await #expect(throws: ConnectorKeyHelper.Failed()) {
            try await helper.clear()
        }
    }
}

private extension ConnectorKeyHelperTests.RecordingRunner {
    func setStatus(_ status: Int32?) {
        statusToReturn = status
    }
}
