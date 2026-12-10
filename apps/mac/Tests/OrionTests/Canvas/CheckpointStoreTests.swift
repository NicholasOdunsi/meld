import Foundation
import Testing
@testable import Orion

@MainActor
struct CheckpointStoreTests {
    @Test func restorePutsTheWorktreeBackAndLeavesTheBranch() async throws {
        let root = try await makeRepo(commitHello: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let git = SystemGit()
        let headBefore = await git.run(["rev-parse", "HEAD"], in: root, environment: [:])
        let store = CheckpointStore(git: git)
        let starID = "Star-ABC"

        let saved = try #require(await store.save("Saved", starID: starID, worktree: root))
        try Data("changed\n".utf8).write(to: root.appending(path: "hello.txt"))
        try Data("new\n".utf8).write(to: root.appending(path: "extra.txt"))
        let edited = try #require(await store.save("Edited", starID: starID, worktree: root))
        #expect(edited.id != saved.id)

        #expect(await store.restore(saved, starID: starID, worktree: root))

        let hello = try String(contentsOf: root.appending(path: "hello.txt"), encoding: .utf8)
        #expect(hello == "hello\n")
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "extra.txt").path))

        let status = await git.run(["status", "--porcelain"], in: root, environment: [:])
        #expect(status.status == 0)
        #expect(status.output.trimmingCharacters(in: .whitespacesAndNewlines) == "")

        let branch = await git.run(["log", "--format=%s"], in: root, environment: [:])
        #expect(branch.output.split(whereSeparator: \.isNewline).map(String.init) == ["initial"])
        let headAfter = await git.run(["rev-parse", "HEAD"], in: root, environment: [:])
        #expect(headAfter.output == headBefore.output)

        let checkpoints = await store.list(starID: starID, worktree: root)
        #expect(checkpoints.map(\.label) == ["Before going back", "Edited", "Saved"])
        #expect(checkpoints.last?.id == saved.id)
        let ref = await git.run(["rev-parse", "--verify", "refs/orion/checkpoints/star-abc"], in: root, environment: [:])
        #expect(ref.status == 0)
        #expect(ref.output.trimmingCharacters(in: .whitespacesAndNewlines) == checkpoints.first?.id)
    }

    @Test func restoreRemovesAFileThatWasRenamedAfterTheCheckpoint() async throws {
        let root = try await makeRepo(commitHello: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let git = SystemGit()
        // `git diff` reports a moved file as a rename, not an added path, unless told otherwise.
        let renames = await git.run(["config", "diff.renames", "true"], in: root, environment: [:])
        try #require(renames.status == 0)
        let store = CheckpointStore(git: git)
        let saved = try #require(await store.save("Saved", starID: "star", worktree: root))

        try FileManager.default.moveItem(at: root.appending(path: "hello.txt"), to: root.appending(path: "greeting.txt"))
        #expect(await store.restore(saved, starID: "star", worktree: root))

        let hello = try String(contentsOf: root.appending(path: "hello.txt"), encoding: .utf8)
        #expect(hello == "hello\n")
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "greeting.txt").path))
        let status = await git.run(["status", "--porcelain"], in: root, environment: [:])
        #expect(status.output.trimmingCharacters(in: .whitespacesAndNewlines) == "")
    }

    @Test func anUnchangedSaveReturnsTheParentCheckpoint() async throws {
        let root = try await makeRepo(commitHello: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CheckpointStore()
        let first = try #require(await store.save("First", starID: "Star-ABC", worktree: root))
        let again = try #require(await store.save("Again", starID: "Star-ABC", worktree: root))
        #expect(again == first)
        let listed = await store.list(starID: "Star-ABC", worktree: root)
        #expect(listed.map(\.label) == ["First"])
    }

    @Test func saveSnapshotsAWorktreeThatHasNoCommits() async throws {
        let root = try await makeRepo(commitHello: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("draft\n".utf8).write(to: root.appending(path: "draft.txt"))
        let store = CheckpointStore()
        let saved = try #require(await store.save("Draft", starID: "no-commits", worktree: root))
        #expect(saved.label == "Draft")
        let head = await SystemGit().run(["rev-parse", "--verify", "-q", "HEAD"], in: root, environment: [:])
        #expect(head.status != 0)
        let listed = await store.list(starID: "no-commits", worktree: root)
        #expect(listed.map(\.id) == [saved.id])
        let draft = try String(contentsOf: root.appending(path: "draft.txt"), encoding: .utf8)
        #expect(draft == "draft\n")
    }

    private func makeRepo(commitHello: Bool) async throws -> URL {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(
            path: "orion-checkpoint-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let git = SystemGit()
        do {
            let initialized = await git.run(["init", "-b", "main"], in: root, environment: [:])
            try #require(initialized.status == 0)
            let email = await git.run(["config", "user.email", "test@example.com"], in: root, environment: [:])
            let name = await git.run(["config", "user.name", "Test"], in: root, environment: [:])
            let signing = await git.run(["config", "commit.gpgsign", "false"], in: root, environment: [:])
            try #require(email.status == 0 && name.status == 0 && signing.status == 0)
            if commitHello {
                try Data("hello\n".utf8).write(to: root.appending(path: "hello.txt"))
                let added = await git.run(["add", "hello.txt"], in: root, environment: [:])
                let committed = await git.run(["commit", "--no-verify", "-m", "initial"], in: root, environment: [:])
                try #require(added.status == 0 && committed.status == 0)
            }
            return root
        } catch {
            try? files.removeItem(at: root)
            throw error
        }
    }
}
