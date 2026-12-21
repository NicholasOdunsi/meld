import Foundation

/// Sparkle replaces Orion.app, while launchd runs the copy installed by pairing.
struct ConnectorUpdate: Sendable {
    var root = ConnectorKeyHelper.defaultRoot
    var runner: any ConnectorKeyHelper.ProcessRunning = SubprocessRunner()

    enum Failure: Error { case restartFailed }

    func install(from bundle: URL, build: Int) async throws {
        let files = FileManager.default
        let current = root.appending(path: "connector/current")
        let agent = current.appending(path: "agent.mjs")
        let cli = current.appending(path: "cli.mjs")
        guard files.fileExists(atPath: bundle.path),
              files.fileExists(atPath: root.appending(path: "config.json").path),
              files.fileExists(atPath: agent.path) else { return }

        // An older copy of Orion must not downgrade a newer release.
        let stamp = current.appending(path: "orion-build")
        if let value = try? String(contentsOf: stamp, encoding: .utf8),
           let installed = Int(value), installed > build { return }

        // Read both resources before touching the installation. Each script is
        // standalone, so a reader always gets a complete executable.
        let newAgent = try Data(contentsOf: bundle.appending(path: "agent.mjs"))
        let newCLI = try Data(contentsOf: bundle.appending(path: "cli.mjs"))
        let previous = try Data(contentsOf: agent)
        let oldCLI = files.fileExists(atPath: cli.path) ? try Data(contentsOf: cli) : nil
        if oldCLI != newCLI {
            try newCLI.write(to: cli, options: .atomic)
        }
        do {
            if previous != newAgent {
                try newAgent.write(to: agent, options: .atomic)
                let status = await runner.run(
                    executable: URL(fileURLWithPath: "/bin/launchctl"),
                    arguments: ["kickstart", "-k", "gui/\(getuid())/com.meld.agent"],
                    stdin: Data()
                )
                guard status == 0 else {
                    try previous.write(to: agent, options: .atomic)
                    throw Failure.restartFailed
                }
            }
        } catch {
            if oldCLI != newCLI {
                if let oldCLI { try oldCLI.write(to: cli, options: .atomic) }
                else { try files.removeItem(at: cli) }
            }
            throw error
        }
        try String(build).write(to: stamp, atomically: true, encoding: .utf8)
    }
}
