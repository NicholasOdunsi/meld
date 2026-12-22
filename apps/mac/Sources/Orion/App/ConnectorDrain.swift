import Foundation

/// The running agent stops claiming work as it answers idle. A
/// snapshot alone would race the next task.claim. Keep the request present
/// through the new agent's health check, including any rollback.
struct ConnectorDrain: Sendable {
    let current: URL
    let runningPID: @Sendable () throws -> Int32?
    let poll: Duration
    private var request: URL { current.appending(path: "update-drain") }
    private var state: URL { current.appending(path: "update-state") }

    /// Waits as long as the agent reports work. With a `limit`, an agent that
    /// never answers at all is treated as hung, since a live one polls each second.
    func acquire(replyWithin limit: Duration? = nil) async throws {
        let challenge = "\(getpid()):\(UUID().uuidString)"
        try challenge.write(to: request, atomically: true, encoding: .utf8)
        // Sleep must not count as silence.
        let started = SuspendingClock.now
        while let pid = try runningPID() {
            let reply = try? String(contentsOf: state, encoding: .utf8)
            if reply == "\(challenge):\(pid):idle" { return }
            if let limit, reply != "\(challenge):\(pid):busy", SuspendingClock.now - started >= limit { return }
            try await Task.sleep(for: poll)
        }
    }

    func release() {
        try? FileManager.default.removeItem(at: request)
        try? FileManager.default.removeItem(at: state)
    }

    static func launchAgentPID() throws -> Int32? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["list", "com.meld.agent"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ConnectorUpdate.Failure.restartFailed }
        let job = String(decoding: data, as: UTF8.self)
        guard let match = job.firstMatch(of: /"PID"\s*=\s*(\d+);/) else {
            guard job.contains("\"Label\""), !job.contains("\"PID\"") else {
                throw ConnectorUpdate.Failure.restartFailed
            }
            return nil
        }
        return Int32(match.1)
    }
}
