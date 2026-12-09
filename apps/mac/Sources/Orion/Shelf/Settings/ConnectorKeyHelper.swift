import Foundation

/// Runs the installed connector's `key set|clear openrouter` command so
/// Settings can store or remove the OpenRouter key the OpenCode engine
/// uses. The app passes the key over stdin and the connector writes it to Keychain.
struct ConnectorKeyHelper: Sendable {
    /// Everything that actually launches a process, behind a protocol so
    /// tests never touch the real installed connector.
    protocol ProcessRunning: Sendable {
        /// Runs `executable arguments`, writes `stdin` to the child's
        /// standard input, then closes it. Returns the exit code.
        func run(executable: URL, arguments: [String], stdin: Data) async -> Int32?
    }

    struct Failed: Error, Equatable {}

    let root: URL
    let runner: ProcessRunning

    init(root: URL = ConnectorKeyHelper.defaultRoot, runner: ProcessRunning = SubprocessRunner()) {
        self.root = root
        self.runner = runner
    }

    static var defaultRoot: URL {
        URL.applicationSupportDirectory.appending(path: "Meld", directoryHint: .isDirectory)
    }

    /// Pairing installs the CLI beside the agent. Until a provider installs the
    /// managed runtime, the LaunchAgent records the Node used during pairing.
    static func command(root: URL) -> (executable: URL, arguments: [String]) {
        let node = root.appending(path: "runtime/current/bin/node")
        let cli = root.appending(path: "connector/current/cli.mjs")
        if !FileManager.default.isExecutableFile(atPath: node.path),
           let pairingNode = launchAgentNode(root: root) {
            return (pairingNode, [cli.path])
        }
        return (node, [cli.path])
    }

    private struct LaunchAgent: Decodable {
        let ProgramArguments: [String]
    }

    private static func launchAgentNode(root: URL) -> URL? {
        let plist = root.deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "LaunchAgents/com.meld.agent.plist")
        guard let data = try? Data(contentsOf: plist),
              let agent = try? PropertyListDecoder().decode(LaunchAgent.self, from: data),
              let node = agent.ProgramArguments.first,
              node.hasPrefix("/"),
              FileManager.default.isExecutableFile(atPath: node) else { return nil }
        return URL(fileURLWithPath: node)
    }

    /// Writes `key` to the connector's stdin; it never appears in the
    /// process arguments (which would leak it to `ps`/Activity Monitor).
    func save(_ key: String) async throws {
        try await run(subcommand: ["key", "set", "openrouter"], stdin: key)
    }

    func clear() async throws {
        try await run(subcommand: ["key", "clear", "openrouter"], stdin: "")
    }

    private func run(subcommand: [String], stdin: String) async throws {
        let (node, cliArguments) = Self.command(root: root)
        let status = await runner.run(executable: node, arguments: cliArguments + subcommand, stdin: Data(stdin.utf8))
        guard status == 0 else { throw Failed() }
    }
}

/// The real process runner: launches `executable`, writes `stdin`, and
/// waits for it to exit. `Process` is not `Sendable`; it is only touched
/// by the one blocking job it owns.
struct SubprocessRunner: ConnectorKeyHelper.ProcessRunning {
    private final class Job: @unchecked Sendable {
        let process = Process()
    }

    func run(executable: URL, arguments: [String], stdin: Data) async -> Int32? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let job = Job()
                let process = job.process
                process.executableURL = executable
                process.arguments = arguments
                let input = Pipe()
                process.standardInput = input
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: nil)
                    return
                }
                try? input.fileHandleForWriting.write(contentsOf: stdin)
                try? input.fileHandleForWriting.close()
                process.waitUntilExit()
                continuation.resume(returning: process.terminationStatus)
            }
        }
    }
}
