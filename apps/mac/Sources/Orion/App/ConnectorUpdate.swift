import Foundation

/// Sparkle replaces Orion.app, while launchd runs the copy installed by pairing.
struct ConnectorUpdate: Sendable {
    var root = ConnectorKeyHelper.defaultRoot
    var runner: any ConnectorKeyHelper.ProcessRunning = SubprocessRunner()
    var healthTimeout: Duration = .seconds(60)
    var runningPID: @Sendable () throws -> Int32? = ConnectorDrain.launchAgentPID
    var poll: Duration = .seconds(2)
    /// A live agent answers every second. Silence this long means it has hung.
    var replyTimeout: Duration = .seconds(30)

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

        let drain = ConnectorDrain(current: current, runningPID: runningPID, poll: poll)
        defer { drain.release() }
        let legacy = previous.appending(path: "legacy-pid")
        // If Orion exited mid-update, finish or undo it before taking a new backup.
        if let interrupted = try version(at: pending) {
            let backup = previous.appending(path: "agent.mjs")
            if try Data(contentsOf: current.appending(path: "agent.mjs")) == Data(contentsOf: backup) {
                // Orion exited before replacing the agent, or after restoring it.
                try restoreFiles()
                try files.removeItem(at: pending)
            } else if connected {
                try commit(interrupted)
            } else {
                // Never kill an old process which cannot report its work.
                if let saved = try? String(contentsOf: legacy, encoding: .utf8),
                   let pid = Int32(saved), try runningPID() == pid { return }
                // The new agent may have only just started, as at login.
                try await waitForConnection()
                guard files.fileExists(atPath: pending.path) else { return }
                if !connected {
                    try await drain.acquire(replyWithin: replyTimeout)
                    guard files.fileExists(atPath: pending.path) else { return }
                    guard connected else { return try await rollback() }
                }
                try commit(interrupted)
            }
        }
        let agent = current.appending(path: "agent.mjs")
        let oldAgent = try Data(contentsOf: agent)
        let installed = try installedVersion(of: oldAgent)
        if let number = installed.flatMap(Int.init), number >= build { return }

        let cli = current.appending(path: "cli.mjs")
        let newAgent = try Data(contentsOf: bundle.appending(path: "agent.mjs"))
        let newCLI = try Data(contentsOf: bundle.appending(path: "cli.mjs"))
        // Source builds do not share the release counter. Only a strict
        // descendant (in the signed release's Git history) may replace one.
        if let installed, Int(installed) == nil {
            let fields = installed.split(separator: ":")
            guard fields.count == 3, fields[0] == "source",
                  let history = try? String(contentsOf: bundle.appending(path: "ancestors"), encoding: .utf8),
                  history.split(separator: "\n").contains(fields[2]) else { return }
        }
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
        let supportsDrain = oldAgent.starts(with: Data("// meld-build ".utf8))
        let legacyPID = supportsDrain ? nil : try runningPID()
        if let legacyPID {
            try String(legacyPID).write(to: legacy, atomically: true, encoding: .utf8)
        } else {
            try? files.removeItem(at: legacy)
            try await drain.acquire()
            // CLI pairing may have replaced the installation while we waited.
            guard try Data(contentsOf: agent) == oldAgent else { return }
        }
        try clearProbe()
        try String(build).write(to: pending, atomically: true, encoding: .utf8)
        do {
            try newCLI.write(to: cli, options: .atomic)
            try newAgent.write(to: agent, options: .atomic)
            // Only a process started after both scripts were installed can
            // capture this challenge. An older session's ack cannot satisfy it.
            try UUID().uuidString.write(to: token, atomically: true, encoding: .utf8)
            if let legacyPID {
                // The pre-drain connector cannot prove idleness. Stage the
                // files for its next natural start, without sending a signal.
                while kill(legacyPID, 0) == 0 {
                    try await Task.sleep(for: .seconds(10))
                }
                guard files.fileExists(atPath: pending.path) else { return }
                if !connected {
                    try await drain.acquire(replyWithin: replyTimeout)
                    if try runningPID() == nil { try await restart() }
                }
            } else {
                try await restart()
            }
            try await waitForConnection()
            guard files.fileExists(atPath: pending.path) else { return }
            guard connected else { throw Failure.connectionTimeout }
        } catch {
            guard files.fileExists(atPath: pending.path) else { return }
            if let legacyPID, kill(legacyPID, 0) == 0 {
                try restoreFiles()
                try files.removeItem(at: pending)
            } else {
                // The replacement may have resumed work, for example if the Mac
                // slept past its pause limit. Ask it again before killing it.
                try await drain.acquire(replyWithin: replyTimeout)
                guard files.fileExists(atPath: pending.path) else { return }
                if connected { return try commit(build) }
                try await rollback()
            }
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

    /// The script says what is really installed, even if it was copied in by
    /// hand. Only agents from before the build header rely on the stamp.
    private func installedVersion(of agent: Data) throws -> String? {
        let header = String(decoding: agent.prefix(200), as: UTF8.self).prefix { $0 != "\n" }
        if let match = header.wholeMatch(of: /\/\/ meld-build (\d+) (\d+) ([a-f0-9]+)/) {
            return match.1 == "0" ? "source:\(match.2):\(match.3)" : String(match.1)
        }
        return files.fileExists(atPath: stamp.path) ? try String(contentsOf: stamp, encoding: .utf8) : nil
    }

    /// Returns once the new agent connects, the time runs out, or a new
    /// pairing replaces the update. Time the Mac spends asleep doesn't count.
    private func waitForConnection() async throws {
        let deadline = SuspendingClock.now + healthTimeout
        while !connected, files.fileExists(atPath: pending.path), SuspendingClock.now < deadline {
            try await Task.sleep(for: .milliseconds(500))
        }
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

    private func restoreFiles() throws {
        try clearProbe()
        let cli = previous.appending(path: "cli.mjs")
        try replaceCLI(files.fileExists(atPath: cli.path) ? Data(contentsOf: cli) : nil, in: current)
        try Data(contentsOf: previous.appending(path: "agent.mjs"))
            .write(to: current.appending(path: "agent.mjs"), options: .atomic)
    }

    private func rollback() async throws {
        try restoreFiles()
        try await restart()
        try files.removeItem(at: pending)
    }
}
