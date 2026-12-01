import Foundation

/// Runs the installed connector's `key set|clear openrouter` command so
/// Settings can store or remove the OpenRouter key the OpenCode engine
/// uses, without the Mac app ever holding or sending the key itself —
/// Keychain writes happen inside the connector process, over its stdin.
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

    /// `node = root/runtime/current/bin/node` (installed by Task... the
    /// runtime installer), `cli = root/connector/current/cli.mjs` — the
    /// path `apps/connector/src/cli.ts` builds to (`tsup.config.ts` emits
    /// `dist/cli.mjs`, copied into place the same way `dist/agent.mjs`
    /// is), matching `connectorPaths()` in
    /// `apps/connector/src/config/paths.ts` (`bundleDir =
    /// root/connector/current`, runtime node at
    /// `runtimeCurrent/bin/node`).
    static func command(root: URL) -> (executable: URL, arguments: [String]) {
        let node = root.appending(path: "runtime/current/bin/node")
        let cli = root.appending(path: "connector/current/cli.mjs")
        return (node, [cli.path])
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
