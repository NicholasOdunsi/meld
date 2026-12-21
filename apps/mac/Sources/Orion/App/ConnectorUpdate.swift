import Foundation

/// Sparkle replaces Orion.app, while launchd runs the copy installed by pairing.
struct ConnectorUpdate: Sendable {
    var root = ConnectorKeyHelper.defaultRoot
    var runner: any ConnectorKeyHelper.ProcessRunning = SubprocessRunner()
    var healthTimeout: Duration = .seconds(60)

    enum Failure: Error { case restartFailed, connectionTimeout, invalidVersion, lockFailed }

    private var files: FileManager { .default }
    private var connector: URL { root.appending(path: "connector") }
    private var current: URL { connector.appending(path: "current") }
    private var previous: URL { connector.appending(path: "previous") }
    private var pending: URL { previous.appending(path: "pending") }
    private var stamp: URL { current.appending(path: "orion-build") }
    private var token: URL { current.appending(path: "update-token") }
    private var ack: URL { current.appending(path: "update-ack") }

    func install(from bundle: URL, build: Int) async throws {
        guard build > 0, files.fileExists(atPath: bundle.path),
              files.fileExists(atPath: root.appending(path: "config.json").path),
              files.fileExists(atPath: current.appending(path: "agent.mjs").path) else { return }

        // Two copies of Orion must never replace each other's rollback files.
        let lock = open(connector.appending(path: "update.lock").path, O_CREAT | O_RDWR, 0o600)
        guard lock >= 0 else { throw Failure.lockFailed }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { return }

        // If Orion exited mid-update, finish or undo it before taking a new backup.
        if let interrupted = try version(at: pending) {
            if connected {
                try commit(interrupted)
            } else {
                try await rollback()
                return
            }
        }
        if let installed = try version(at: stamp), installed >= build { return }

        let agent = current.appending(path: "agent.mjs")
        let cli = current.appending(path: "cli.mjs")
        let newAgent = try Data(contentsOf: bundle.appending(path: "agent.mjs"))
        let newCLI = try Data(contentsOf: bundle.appending(path: "cli.mjs"))
        let oldAgent = try Data(contentsOf: agent)
        let oldCLI = files.fileExists(atPath: cli.path) ? try Data(contentsOf: cli) : nil
        if oldAgent != newAgent || oldCLI != newCLI {
            try files.createDirectory(at: previous, withIntermediateDirectories: true)
            try oldAgent.write(to: previous.appending(path: "agent.mjs"), options: .atomic)
            try replaceCLI(oldCLI, in: previous)
        }
        // A CLI-only change cannot affect the running agent.
        if oldAgent == newAgent {
            if oldCLI != newCLI { try newCLI.write(to: cli, options: .atomic) }
            try String(build).write(to: stamp, atomically: true, encoding: .utf8)
            return
        }
        try clearProbe()
        try String(build).write(to: pending, atomically: true, encoding: .utf8)
        do {
            try newCLI.write(to: cli, options: .atomic)
            try newAgent.write(to: agent, options: .atomic)
            // Only a process started after both scripts were installed can
            // capture this challenge. An older session's ack cannot satisfy it.
            try UUID().uuidString.write(to: token, atomically: true, encoding: .utf8)
            try await restart()
            let deadline = ContinuousClock.now + healthTimeout
            while !connected {
                guard ContinuousClock.now < deadline else { throw Failure.connectionTimeout }
                try await Task.sleep(for: .milliseconds(500))
            }
        } catch {
            try await rollback()
            throw error
        }
        try commit(build)
    }

    private func version(at url: URL) throws -> Int? {
        guard files.fileExists(atPath: url.path) else { return nil }
        guard let value = Int(try String(contentsOf: url, encoding: .utf8)), value > 0 else {
            throw Failure.invalidVersion
        }
        return value
    }

    private var connected: Bool {
        guard let challenge = try? String(contentsOf: token, encoding: .utf8),
              UUID(uuidString: challenge) != nil else { return false }
        return (try? String(contentsOf: ack, encoding: .utf8)) == challenge
    }

    private func restart() async throws {
        let status = await runner.run(
            executable: URL(fileURLWithPath: "/bin/launchctl"),
            arguments: ["kickstart", "-k", "gui/\(getuid())/com.meld.agent"],
            stdin: Data()
        )
        guard status == 0 else { throw Failure.restartFailed }
    }

    private func replaceCLI(_ data: Data?, in directory: URL) throws {
        let cli = directory.appending(path: "cli.mjs")
        if let data { try data.write(to: cli, options: .atomic) }
        else if files.fileExists(atPath: cli.path) { try files.removeItem(at: cli) }
    }

    private func clearProbe() throws {
        for file in [token, ack] where files.fileExists(atPath: file.path) {
            try files.removeItem(at: file)
        }
    }

    private func commit(_ build: Int) throws {
        try String(build).write(to: stamp, atomically: true, encoding: .utf8)
        try files.removeItem(at: pending)
        try clearProbe()
    }

    private func rollback() async throws {
        try clearProbe()
        let cli = previous.appending(path: "cli.mjs")
        try replaceCLI(files.fileExists(atPath: cli.path) ? Data(contentsOf: cli) : nil, in: current)
        try Data(contentsOf: previous.appending(path: "agent.mjs"))
            .write(to: current.appending(path: "agent.mjs"), options: .atomic)
        try await restart()
        try files.removeItem(at: pending)
    }
}
