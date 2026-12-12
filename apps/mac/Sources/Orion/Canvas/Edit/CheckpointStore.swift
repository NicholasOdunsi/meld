import Foundation
import Observation
import OrionAppCore
import Synchronization

protocol GitRunning: Sendable {
    func run(_ arguments: [String], in directory: URL, environment: [String: String]) async -> (status: Int32, output: String)
}

/// Runs `/usr/bin/git` and gives up after 20 seconds.
///
/// `Process` is not `Sendable`, so it stays on the background queue that launches it. The timeout is the same queue
/// watching `isRunning`, which is why this does not need `@unchecked Sendable` the way `PreviewEditHelper` does.
struct SystemGit: GitRunning {
    private static let timeout: TimeInterval = 20

    func run(_ arguments: [String], in directory: URL, environment: [String: String]) async -> (status: Int32, output: String) {
        let arguments = arguments
        let directory = directory
        let environment = environment
        return await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: Self.execute(arguments, in: directory, environment: environment))
            }
        }
    }

    private static func execute(
        _ arguments: [String],
        in directory: URL,
        environment: [String: String]
    ) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = mergedEnvironment(environment)
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        let collected = GitCollectedOutput()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                collected.state.withLock { $0.sawEnd = true }
            } else {
                collected.state.withLock { $0.data.append(chunk) }
            }
        }
        do {
            try process.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            return (status: 1, output: "")
        }

        let deadline = Date.now.addingTimeInterval(timeout)
        while process.isRunning, Date.now < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
        }
        process.waitUntilExit()

        let end = Date.now.addingTimeInterval(2)
        while Date.now < end, collected.state.withLock({ !$0.sawEnd }) {
            Thread.sleep(forTimeInterval: 0.01)
        }
        if !collected.state.withLock({ $0.sawEnd }) {
            pipe.fileHandleForReading.readabilityHandler = nil
            let remainder = pipe.fileHandleForReading.readDataToEndOfFile()
            collected.state.withLock { $0.data.append(remainder) }
        }
        let text = collected.state.withLock { String(decoding: $0.data, as: UTF8.self) }
        return (status: process.terminationStatus, output: text)
    }

    /// Checkpoints always use the worktree directory, never a `GIT_DIR` inherited from whoever launched Orion.
    private static func mergedEnvironment(_ overrides: [String: String]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["GIT_DIR"] = nil
        env["GIT_WORK_TREE"] = nil
        env["GIT_INDEX_FILE"] = nil
        env["GIT_TERMINAL_PROMPT"] = "0"
        for (key, value) in overrides {
            env[key] = value
        }
        return env
    }
}

private final class GitCollectedOutput: Sendable {
    let state = Mutex((data: Data(), sawEnd: false))
}

/// Snapshots a build worktree on `refs/orion/checkpoints/<star>` without moving HEAD, the index, or the branch.
@MainActor
@Observable
final class CheckpointStore {
    private enum MatchingTree {
        /// Same files as the latest checkpoint: hand that checkpoint back.
        case returnParent
        /// Write a commit even when the files already match. Going back needs its own "Before going back" checkpoint.
        case makeCommit
    }

    private static let author = [
        "GIT_AUTHOR_NAME": "Orion",
        "GIT_AUTHOR_EMAIL": "orion@localhost",
        "GIT_COMMITTER_NAME": "Orion",
        "GIT_COMMITTER_EMAIL": "orion@localhost",
    ]

    @ObservationIgnored private let git: any GitRunning

    init(git: any GitRunning = SystemGit()) {
        self.git = git
    }

    func list(starID: String, worktree: URL) async -> [Checkpoint] {
        let result = await git.run(
            CheckpointPlan.logArguments(ref: CheckpointPlan.ref(for: starID)),
            in: worktree,
            environment: [:]
        )
        guard result.status == 0 else { return [] }
        return CheckpointPlan.parseLog(result.output)
    }

    func save(_ label: String, starID: String, worktree: URL) async -> Checkpoint? {
        await makeCheckpoint(label, starID: starID, worktree: worktree, matchingTree: .returnParent)
    }

    /// Saves where the files are now, removes paths that appeared after `checkpoint`, then checks the worktree out of that snapshot.
    func restore(_ checkpoint: Checkpoint, starID: String, worktree: URL) async -> Bool {
        guard !checkpoint.id.isEmpty,
              let saved = await makeCheckpoint(
                "Before going back",
                starID: starID,
                worktree: worktree,
                matchingTree: .makeCommit
              )
        else { return false }

        // Without --no-renames a moved file shows as "R", not "A", and would survive going back.
        let diff = await git.run(
            ["diff", "--name-status", "--no-renames", checkpoint.id, saved.id],
            in: worktree,
            environment: [:]
        )
        guard diff.status == 0 else { return false }
        let files = FileManager.default
        for path in CheckpointPlan.addedFiles(diff.output) {
            guard let url = worktreeFile(worktree, relative: path) else { return false }
            guard files.fileExists(atPath: url.path) else { continue }
            do {
                try files.removeItem(at: url)
            } catch {
                return false
            }
        }
        let restored = await git.run(
            ["restore", "--source=\(checkpoint.id)", "--worktree", "--", "."],
            in: worktree,
            environment: [:]
        )
        return restored.status == 0
    }

    private func makeCheckpoint(
        _ label: String,
        starID: String,
        worktree: URL,
        matchingTree: MatchingTree
    ) async -> Checkpoint? {
        let ref = CheckpointPlan.ref(for: starID)
        let parent = await revision(ref, worktree: worktree)
        let index = FileManager.default.temporaryDirectory
            .appending(path: "orion-checkpoint-\(UUID().uuidString).index")
        defer {
            try? FileManager.default.removeItem(at: index)
            try? FileManager.default.removeItem(at: URL(filePath: index.path + ".lock"))
        }
        let indexEnvironment = ["GIT_INDEX_FILE": index.path]
        let planned = CheckpointPlan.snapshot(label: label, parent: parent)
        guard planned.count >= 4 else { return nil }
        guard await readTree(planned[0], environment: indexEnvironment, worktree: worktree) else { return nil }

        var tree: String?
        for command in planned.dropFirst().prefix(2) {
            let step = await git.run(command, in: worktree, environment: indexEnvironment)
            guard step.status == 0 else { return nil }
            if command.first == "write-tree" {
                tree = trimmed(step.output)
            }
        }
        guard let tree, !tree.isEmpty else { return nil }

        if matchingTree == .returnParent, let parent, await treeID(of: parent, worktree: worktree) == tree {
            return await storedCheckpoint(id: parent, starID: starID, worktree: worktree, fallbackLabel: label)
        }

        var created: String?
        for command in planned.dropFirst(3) {
            let arguments = command.map { $0 == "<TREE>" ? tree : $0 }
            let environment = arguments.first == "commit-tree" ? Self.author : [:]
            let step = await git.run(arguments, in: worktree, environment: environment)
            guard step.status == 0 else { return nil }
            if arguments.first == "commit-tree" {
                created = trimmed(step.output)
            }
        }
        guard let created, !created.isEmpty else { return nil }
        let updated = await git.run(["update-ref", ref, created], in: worktree, environment: [:])
        guard updated.status == 0 else { return nil }
        return await storedCheckpoint(id: created, starID: starID, worktree: worktree, fallbackLabel: label)
    }

    /// `read-tree HEAD` fails when the worktree has never been committed. An empty index still lets `add -A` snapshot the files.
    private func readTree(_ command: [String], environment: [String: String], worktree: URL) async -> Bool {
        let read = await git.run(command, in: worktree, environment: environment)
        if read.status == 0 { return true }
        guard command == ["read-tree", "HEAD"] else { return false }
        let head = await git.run(["rev-parse", "--verify", "-q", "HEAD"], in: worktree, environment: [:])
        guard head.status != 0 else { return false }
        let empty = await git.run(["read-tree", "--empty"], in: worktree, environment: environment)
        return empty.status == 0
    }

    private func revision(_ ref: String, worktree: URL) async -> String? {
        let result = await git.run(["rev-parse", "--verify", "-q", ref], in: worktree, environment: [:])
        guard result.status == 0 else { return nil }
        let sha = trimmed(result.output)
        return sha.isEmpty ? nil : sha
    }

    private func treeID(of revision: String, worktree: URL) async -> String? {
        let result = await git.run(["rev-parse", "\(revision)^{tree}"], in: worktree, environment: [:])
        guard result.status == 0 else { return nil }
        let sha = trimmed(result.output)
        return sha.isEmpty ? nil : sha
    }

    private func storedCheckpoint(id: String, starID: String, worktree: URL, fallbackLabel: String) async -> Checkpoint {
        if let match = await list(starID: starID, worktree: worktree).first(where: { $0.id == id }) {
            return match
        }
        return Checkpoint(id: id, date: .now, label: fallbackLabel)
    }

    private func trimmed(_ output: String) -> String {
        output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A path from `git diff`, kept inside the worktree. `..` and links that leave the worktree are refused.
    private func worktreeFile(_ worktree: URL, relative path: String) -> URL? {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\0") else { return nil }
        var file = worktree.standardizedFileURL
        for part in path.split(separator: "/", omittingEmptySubsequences: false) {
            let name = String(part)
            if name.isEmpty || name == "." || name == ".." { return nil }
            file.append(path: name, directoryHint: .notDirectory)
        }
        let root = worktree.standardizedFileURL.resolvingSymlinksInPath()
        let resolved = file.resolvingSymlinksInPath()
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard resolved.path == root.path || resolved.path.hasPrefix(rootPath) else { return nil }
        return file
    }
}
