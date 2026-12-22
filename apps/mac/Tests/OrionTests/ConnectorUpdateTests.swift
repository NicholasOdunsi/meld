import Foundation
import Testing
@testable import Orion

struct ConnectorUpdateTests {
    actor Runner: ConnectorKeyHelper.ProcessRunning {
        enum Response { case failed, silent, connected }
        let current: URL
        var response: Response
        var calls: [[String]] = []
        var started: [String] = []

        init(_ current: URL, _ response: Response) {
            self.current = current
            self.response = response
        }

        func run(executable: URL, arguments: [String], stdin: Data) async -> Int32? {
            calls.append([executable.path] + arguments)
            if let script = try? String(contentsOf: current.appending(path: "agent.mjs"), encoding: .utf8) {
                started.append(script)
            }
            defer { response = .connected }
            switch response {
            case .failed: return 1
            case .silent:
                // Even an ack left over from a different launch must not count.
                try? UUID().uuidString.write(to: current.appending(path: "update-ack"), atomically: true, encoding: .utf8)
            case .connected:
                if let token = try? Data(contentsOf: current.appending(path: "update-token")) {
                    try? token.write(to: current.appending(path: "update-ack"))
                }
            }
            return 0
        }
    }

    @Test(arguments: [Runner.Response.failed, .silent])
    func rollsBackBothFilesAndRestartsBeforeRetrying(_ response: Runner.Response) async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let bundle = root.appending(path: "Connector")
        let current = root.appending(path: "connector/current")
        let previous = root.appending(path: "connector/previous")
        let runner = Runner(current, response)
        let updater = ConnectorUpdate(root: root, runner: runner, healthTimeout: .zero, runningPID: { nil })
        try files.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: bundle.appending(path: "agent.mjs"))
        try Data("cli".utf8).write(to: bundle.appending(path: "cli.mjs"))
        try await updater.install(from: bundle, build: 2)
        #expect(!files.fileExists(atPath: current.path))
        #expect(await runner.calls.isEmpty)

        try files.createDirectory(at: current, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appending(path: "config.json"))
        let stamp = current.appending(path: "orion-build")
        let agent = current.appending(path: "agent.mjs")
        let cli = current.appending(path: "cli.mjs")
        try Data("old".utf8).write(to: agent)
        try Data("old-cli".utf8).write(to: cli)
        try Data("1".utf8).write(to: stamp)
        await #expect(throws: ConnectorUpdate.Failure.self) {
            try await updater.install(from: bundle, build: 2)
        }
        #expect(try Data(contentsOf: agent) == Data("old".utf8))
        #expect(try Data(contentsOf: cli) == Data("old-cli".utf8))
        #expect(try Data(contentsOf: stamp) == Data("1".utf8))
        #expect(await runner.started == ["new", "old"])

        try await updater.install(from: bundle, build: 2)
        try await updater.install(from: bundle, build: 2)
        try Data("older".utf8).write(to: bundle.appending(path: "agent.mjs"))
        try await updater.install(from: bundle, build: 1)
        #expect(try Data(contentsOf: agent) == Data("new".utf8))
        #expect(try Data(contentsOf: cli) == Data("cli".utf8))
        #expect(try Data(contentsOf: stamp) == Data("2".utf8))
        #expect(try Data(contentsOf: previous.appending(path: "agent.mjs")) == Data("old".utf8))
        #expect(try Data(contentsOf: previous.appending(path: "cli.mjs")) == Data("old-cli".utf8))
        #expect(!files.fileExists(atPath: previous.appending(path: "pending").path))
        let restart = ["/bin/launchctl", "kickstart", "-k", "gui/\(getuid())/com.meld.agent"]
        #expect(await runner.calls == [restart, restart, restart])
    }

    @Test func waitsForMatchingIdleResponseBeforeRestart() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let current = root.appending(path: "connector/current")
        try files.createDirectory(at: current, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appending(path: "config.json"))
        let old = Data("// meld-build 0 100 abc\n".utf8)
        try Data("source:100:abc".utf8).write(to: current.appending(path: "orion-build"))
        try Data("123\nabc\n".utf8).write(to: root.appending(path: "ancestors"))
        let agent = current.appending(path: "agent.mjs")
        try old.write(to: agent)
        try Data("new".utf8).write(to: root.appending(path: "agent.mjs"))
        try Data("cli".utf8).write(to: root.appending(path: "cli.mjs"))
        let runner = Runner(current, .connected)
        let updater = ConnectorUpdate(root: root, runner: runner, runningPID: { 42 }, poll: .milliseconds(10))
        let update = Task { try await updater.install(from: root, build: 2) }
        defer { update.cancel() }
        let request = current.appending(path: "update-drain")
        let state = current.appending(path: "update-state")
        for _ in 0..<200 {
            if files.fileExists(atPath: request.path) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let challenge = try String(contentsOf: request, encoding: .utf8)
        for response in ["42:busy", "99:idle"] {
            try "\(challenge):\(response)".write(to: state, atomically: true, encoding: .utf8)
            try await Task.sleep(for: .milliseconds(50))
            #expect(await runner.calls.isEmpty)
            #expect(try Data(contentsOf: agent) == old)
        }
        try "\(challenge):42:idle".write(to: state, atomically: true, encoding: .utf8)
        try await update.value
        #expect(await runner.started == ["new"])
        #expect(!files.fileExists(atPath: request.path))
    }

    @Test(arguments: ["source:300:abc", "source:200:def", "source:unknown", "42"])
    func refusesToOverwriteNewerOrUnorderedPairing(_ version: String) async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let current = root.appending(path: "connector/current")
        try files.createDirectory(at: current, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appending(path: "config.json"))
        let agent = current.appending(path: "agent.mjs")
        try Data("paired".utf8).write(to: agent)
        try Data("123\n".utf8).write(to: root.appending(path: "ancestors"))
        try Data(version.utf8).write(to: current.appending(path: "orion-build"))
        try Data("// meld-build 2 200 abc\n".utf8).write(to: root.appending(path: "agent.mjs"))
        try Data("cli".utf8).write(to: root.appending(path: "cli.mjs"))
        let runner = Runner(current, .connected)
        try await ConnectorUpdate(root: root, runner: runner, runningPID: { nil }).install(from: root, build: 2)
        #expect(await runner.calls.isEmpty)
        #expect(try Data(contentsOf: agent) == Data("paired".utf8))
    }

    @Test func stagesLegacyAgentWithoutKillingAnUnknownTask() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let current = root.appending(path: "connector/current")
        try files.createDirectory(at: current, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appending(path: "config.json"))
        let agent = current.appending(path: "agent.mjs")
        try Data("legacy".utf8).write(to: agent)
        try Data("new".utf8).write(to: root.appending(path: "agent.mjs"))
        try Data("cli".utf8).write(to: root.appending(path: "cli.mjs"))
        let runner = Runner(current, .connected)
        let updater = ConnectorUpdate(root: root, runner: runner, runningPID: { getpid() })
        let update = Task { try await updater.install(from: root, build: 2) }
        for _ in 0..<200 {
            if files.fileExists(atPath: current.appending(path: "update-token").path) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(try Data(contentsOf: agent) == Data("new".utf8))
        update.cancel()
        _ = await update.result
        #expect(await runner.calls.isEmpty)
        #expect(try Data(contentsOf: agent) == Data("legacy".utf8))
    }

    @Test func interruptedInstallRecoversFromDiskBeforeAnyNewUpdate() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let current = root.appending(path: "connector/current")
        let previous = root.appending(path: "connector/previous")
        try files.createDirectory(at: current, withIntermediateDirectories: true)
        try files.createDirectory(at: previous, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appending(path: "config.json"))
        try Data("broken".utf8).write(to: current.appending(path: "agent.mjs"))
        try Data("old".utf8).write(to: previous.appending(path: "agent.mjs"))
        try Data("2".utf8).write(to: previous.appending(path: "pending"))
        let runner = Runner(current, .connected)
        try await ConnectorUpdate(root: root, runner: runner, healthTimeout: .zero, runningPID: { nil })
            .install(from: root, build: 2)
        #expect(await runner.started == ["old"])
        #expect(!files.fileExists(atPath: previous.appending(path: "pending").path))
    }

    /// An installed agent that understands draining, and a release to replace it.
    private func drainable(build: Int = 1) throws -> (root: URL, current: URL, old: Data) {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        let current = root.appending(path: "connector/current")
        try files.createDirectory(at: current, withIntermediateDirectories: true)
        let old = Data("// meld-build \(build) 100 abc\n".utf8)
        try Data("{}".utf8).write(to: root.appending(path: "config.json"))
        try old.write(to: current.appending(path: "agent.mjs"))
        try Data(String(build).utf8).write(to: current.appending(path: "orion-build"))
        try Data("// meld-build 2 200 def\n".utf8).write(to: root.appending(path: "agent.mjs"))
        try Data("cli".utf8).write(to: root.appending(path: "cli.mjs"))
        return (root, current, old)
    }

    /// Waits for a drain request other than `previous` and returns it.
    private func request(in current: URL, after previous: String = "") async throws -> String {
        for _ in 0..<500 {
            if let found = try? String(contentsOf: current.appending(path: "update-drain"), encoding: .utf8),
               found != previous { return found }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw ConnectorUpdate.Failure.connectionTimeout
    }

    private func answer(_ reply: String, in current: URL) throws {
        try reply.write(to: current.appending(path: "update-state"), atomically: true, encoding: .utf8)
    }

    @Test(arguments: [false, true])
    func rollbackWaitsForTheReplacementToFinishItsTasks(connectsLate: Bool) async throws {
        let (root, current, old) = try drainable()
        defer { try? FileManager.default.removeItem(at: root) }
        let agent = current.appending(path: "agent.mjs")
        let runner = Runner(current, .silent)
        let updater = ConnectorUpdate(
            root: root, runner: runner, healthTimeout: .milliseconds(50),
            runningPID: { 42 }, poll: .milliseconds(10)
        )
        let update = Task { try await updater.install(from: root, build: 2) }
        let first = try await request(in: current)
        try answer("\(first):42:idle", in: current)
        let second = try await request(in: current, after: first)
        try answer("\(second):42:busy", in: current)
        try await Task.sleep(for: .milliseconds(100))
        #expect(await runner.calls.count == 1)
        #expect(try Data(contentsOf: agent) != old)

        if connectsLate {
            try Data(contentsOf: current.appending(path: "update-token"))
                .write(to: current.appending(path: "update-ack"))
        }
        try answer("\(second):42:idle", in: current)
        let result = await update.result
        #expect(await runner.calls.count == (connectsLate ? 1 : 2))
        #expect(try Data(contentsOf: agent) == (connectsLate ? Data("// meld-build 2 200 def\n".utf8) : old))
        #expect(try String(contentsOf: current.appending(path: "orion-build"), encoding: .utf8) == (connectsLate ? "2" : "1"))
        if connectsLate { try result.get() }
        else { #expect(throws: ConnectorUpdate.Failure.self) { try result.get() } }
    }

    @Test func rollsBackAReplacementThatNeverAnswers() async throws {
        let (root, current, old) = try drainable()
        defer { try? FileManager.default.removeItem(at: root) }
        let runner = Runner(current, .silent)
        let updater = ConnectorUpdate(
            root: root, runner: runner, healthTimeout: .zero,
            runningPID: { 42 }, poll: .milliseconds(10), replyTimeout: .milliseconds(100)
        )
        let update = Task { try await updater.install(from: root, build: 2) }
        try answer("\(try await request(in: current)):42:idle", in: current)
        await #expect(throws: ConnectorUpdate.Failure.self) { try await update.value }
        #expect(await runner.calls.count == 2)
        #expect(try Data(contentsOf: current.appending(path: "agent.mjs")) == old)
    }

    @Test func interruptionBeforeTheAgentWasReplacedNeedsNoRestart() async throws {
        let files = FileManager.default
        let (root, current, old) = try drainable(build: 3)
        defer { try? files.removeItem(at: root) }
        let previous = root.appending(path: "connector/previous")
        try files.createDirectory(at: previous, withIntermediateDirectories: true)
        try old.write(to: previous.appending(path: "agent.mjs"))
        try Data("old-cli".utf8).write(to: previous.appending(path: "cli.mjs"))
        try Data("half-installed".utf8).write(to: current.appending(path: "cli.mjs"))
        try Data("2".utf8).write(to: previous.appending(path: "pending"))
        let runner = Runner(current, .connected)
        // The installed build is already newer, so only the recovery should run.
        try await ConnectorUpdate(root: root, runner: runner, runningPID: { 42 }).install(from: root, build: 2)
        #expect(await runner.calls.isEmpty)
        #expect(try Data(contentsOf: current.appending(path: "cli.mjs")) == Data("old-cli".utf8))
        #expect(!files.fileExists(atPath: previous.appending(path: "pending").path))
    }

    /// Orion reopened during the connection wait, or both started at login
    /// before the network was up. The new agent answers idle but isn't online.
    @Test(arguments: ["connects", "paired", "offline"])
    func reopeningOrionGivesTheNewAgentTimeToConnect(_ outcome: String) async throws {
        let files = FileManager.default
        let (root, current, old) = try drainable()
        defer { try? files.removeItem(at: root) }
        let previous = root.appending(path: "connector/previous")
        let pending = previous.appending(path: "pending")
        let agent = current.appending(path: "agent.mjs")
        let new = try Data(contentsOf: root.appending(path: "agent.mjs"))
        try files.createDirectory(at: previous, withIntermediateDirectories: true)
        try old.write(to: previous.appending(path: "agent.mjs"))
        try new.write(to: agent)
        try Data("2".utf8).write(to: pending)
        let token = UUID().uuidString
        try token.write(to: current.appending(path: "update-token"), atomically: true, encoding: .utf8)
        let runner = Runner(current, .connected)
        let updater = ConnectorUpdate(
            root: root, runner: runner, healthTimeout: outcome == "offline" ? .milliseconds(300) : .seconds(10),
            runningPID: { 42 }, poll: .milliseconds(10)
        )
        // A live agent answers every request, including one before a rollback.
        let live = Task {
            while !Task.isCancelled {
                if let asked = try? String(contentsOf: current.appending(path: "update-drain"), encoding: .utf8) {
                    try? answer("\(asked):42:idle", in: current)
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        defer { live.cancel() }
        let update = Task { try await updater.install(from: root, build: 2) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(await runner.calls.isEmpty)
        switch outcome {
        case "connects": try token.write(to: current.appending(path: "update-ack"), atomically: true, encoding: .utf8)
        case "paired": try files.removeItem(at: pending)
        default: break
        }
        try await update.value
        #expect(await runner.calls.count == (outcome == "offline" ? 1 : 0))
        #expect(try Data(contentsOf: agent) == (outcome == "offline" ? old : new))
        #expect(!files.fileExists(atPath: pending.path))
        let stamp = try String(contentsOf: current.appending(path: "orion-build"), encoding: .utf8)
        #expect(stamp == (outcome == "connects" ? "2" : "1"))
    }

    @Test(arguments: ["// meld-build 9 900 fff\n", "// meld-build 0 900 fff\n"])
    func keepsANewerAgentCopiedInByHand(_ header: String) async throws {
        let (root, current, _) = try drainable()
        defer { try? FileManager.default.removeItem(at: root) }
        // The stamp still names the build that was there before.
        let agent = current.appending(path: "agent.mjs")
        try Data(header.utf8).write(to: agent)
        try Data("abc\n".utf8).write(to: root.appending(path: "ancestors"))
        let runner = Runner(current, .connected)
        try await ConnectorUpdate(root: root, runner: runner, runningPID: { nil }).install(from: root, build: 2)
        #expect(await runner.calls.isEmpty)
        #expect(try Data(contentsOf: agent) == Data(header.utf8))
    }
}
