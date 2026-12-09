import Foundation
import Synchronization
import Testing
@testable import Orion

@MainActor
struct AutoCheckpointTests {
    @Test func aBurstOfThreeWritesMakesOneSave() async {
        let clock = ManualClock(Date(timeIntervalSince1970: 10_000))
        let git = FakeGit()
        let checkpoints = coordinator(git, clock: clock)
        let helper = ScriptedHelper()
        let editor = editor(helper, checkpoints: checkpoints)
        #expect(EditBurst.quiet == 30)

        await open(editor, helper: helper)
        await write(editor, helper: helper)
        await write(editor, helper: helper)
        await write(editor, helper: helper)
        #expect(helper.ops.filter { $0 == "apply" }.count == 3)
        #expect(git.labels == ["Before your edit"])

        // Twenty seconds after the last write is still the same burst, even though the checkpoint is older.
        clock.advance(20)
        await write(editor, helper: helper)
        clock.advance(20)
        await write(editor, helper: helper)
        #expect(git.labels == ["Before your edit"])

        clock.advance(30)
        await write(editor, helper: helper)
        #expect(git.labels == ["Before your edit", "Before your edit"])
    }

    @Test func aBuildSendMakesOneSave() async {
        let git = FakeGit()
        let checkpoints = coordinator(git, clock: ManualClock(Date(timeIntervalSince1970: 10_000)))
        await checkpoints.beforeBuild(nil)
        await checkpoints.beforeBuild("missing-worktree")
        #expect(git.labels.isEmpty)
        await checkpoints.beforeBuild("star-1")
        #expect(git.labels == ["Before Orion's build"])
    }

    @Test func restoreClearsThatStarsEditHistory() async throws {
        let git = FakeGit()
        let checkpoints = coordinator(git, clock: ManualClock(Date(timeIntervalSince1970: 10_000)))
        let helper = ScriptedHelper()
        let editor = editor(helper, checkpoints: checkpoints)
        await open(editor, helper: helper)
        await write(editor, helper: helper)
        #expect(editor.selection?.canUndo == true)

        let checkpoint = await checkpoints.list(starID: "star-1").first { $0.label == "Before your edit" }
        let saved = try #require(checkpoint)

        var reloads = 0
        let blocked = await checkpoints.restore(
            saved, starID: "star-1", editor: editor,
            locked: { _ in "This Star is still building. Edit once it finishes." },
            reload: { reloads += 1 }
        )
        #expect(blocked == false)
        #expect(editor.selection?.canUndo == true)
        #expect(reloads == 0)

        await open(editor, helper: helper, starID: "star-2")
        await write(editor, helper: helper)
        #expect(editor.selection?.canUndo == true)

        let restored = await checkpoints.restore(
            saved, starID: "star-1", editor: editor, locked: { _ in nil }, reload: { reloads += 1 }
        )
        #expect(restored)
        #expect(editor.starID == "star-2")
        #expect(editor.selection?.canUndo == true)
        #expect(reloads == 1)
        #expect(checkpoints.notice == "Went back. Your previous state is saved as a checkpoint.")
        #expect(git.labels.contains("Before going back"))
        #expect(!git.commandNames.contains("checkout"))
        #expect(!git.commandNames.contains("reset"))
        #expect(!git.commandNames.contains("stash"))
        #expect(!git.commandNames.contains("commit"))

        await open(editor, helper: helper, starID: "star-1")
        #expect(editor.selection?.canUndo == false)
        #expect(editor.selection?.canRedo == false)
    }

    @Test func aLockedEditDoesNotSave() async {
        let git = FakeGit()
        let checkpoints = coordinator(git, clock: ManualClock(Date(timeIntervalSince1970: 10_000)))
        let helper = ScriptedHelper()
        let editor = editor(
            helper, checkpoints: checkpoints,
            lock: "This Star is still building. Edit once it finishes."
        )
        await open(editor, helper: helper)
        let applies = helper.ops.filter { $0 == "apply" }.count
        await write(editor, helper: helper)
        #expect(helper.ops.filter { $0 == "apply" }.count == applies)
        #expect(git.labels.isEmpty)
    }

    private func coordinator(_ git: FakeGit, clock: ManualClock) -> CheckpointCoordinator {
        CheckpointCoordinator(
            store: CheckpointStore(git: git),
            worktree: { starID in
                starID == "missing-worktree" ? nil : URL(fileURLWithPath: "/tmp/orion-checkpoint-worktree")
            },
            clock: { clock.now }
        )
    }

    private func editor(_ helper: ScriptedHelper, checkpoints: CheckpointCoordinator, lock: String? = nil) -> PreviewEditor {
        PreviewEditor(
            helper: helper,
            root: { _ in URL(fileURLWithPath: "/tmp/orion-checkpoint-worktree") },
            lockReason: { _ in lock },
            send: { _, starID in
                await checkpoints.beforeBuild(starID)
                return true
            },
            beforeWrite: { starID in await checkpoints.beforeEdit(starID) }
        )
    }

    private func open(_ editor: PreviewEditor, helper: ScriptedHelper, starID: String = "star-1") async {
        helper.enqueue(Self.inspectJSON)
        if editor.starID == starID { editor.stop() }
        editor.toggle(starID)
        editor.receive(.picked(PreviewPick(
            src: .init(file: "app/page.tsx", line: 4, column: 7), tag: "p", text: "Hi", html: "<p>Hi</p>", computed: [:])))
        await editor.settle()
    }

    private func write(_ editor: PreviewEditor, helper: ScriptedHelper) async {
        helper.enqueue(Self.tweakJSON)
        await editor.handle(.tweak(field: "color", value: "#ff0000", index: nil))
    }

    private static let fieldsJSON = """
    {"text":{"editable":true,"value":"Hi"},"color":{"editable":true,"value":null},"backgroundColor":{"editable":true,"value":null},\
    "fontSize":{"editable":true,"value":null},"fontWeight":{"editable":true,"value":null},"fontFamily":{"editable":true,"value":null},\
    "padding":{"editable":true,"value":null},"gap":{"editable":true,"value":null},"borderRadius":{"editable":true,"value":null},\
    "width":{"editable":true,"value":null},"height":{"editable":true,"value":null}}
    """

    private static let inspectJSON = "{\"ok\":true,\"fields\":\(fieldsJSON),\"changes\":[]}"
    private static let tweakJSON = """
    {"ok":true,"fields":\(fieldsJSON),"changes":[{"path":"app/page.tsx","before":"A","after":"B"}]}
    """
}

@MainActor
private final class ManualClock {
    var now: Date
    init(_ now: Date) { self.now = now }
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

private final class ScriptedHelper: PreviewEditRunning, Sendable {
    private struct State: Sendable {
        var replies: [Data] = []
        var ops: [String] = []
    }

    private let state = Mutex(State())

    func enqueue(_ json: String) {
        state.withLock { $0.replies.append(Data(json.utf8)) }
    }

    var ops: [String] { state.withLock { $0.ops } }

    func run(_ request: Data) async -> Data? {
        let op = Self.operation(in: request)
        return state.withLock { state in
            state.ops.append(op)
            guard !state.replies.isEmpty else { return nil }
            return state.replies.removeFirst()
        }
    }

    private static func operation(in request: Data) -> String {
        let object = try? JSONSerialization.jsonObject(with: request) as? [String: Any]
        return object?["op"] as? String ?? ""
    }
}

private final class FakeGit: GitRunning, Sendable {
    private struct Commit: Sendable {
        var id: String
        var tree: String
        var label: String
        var date: Date
    }

    private struct State: Sendable {
        var commands: [[String]] = []
        var created: [String] = []
        var staged: Commit?
        var latest: [String: String] = [:]
        var log: [String: [Commit]] = [:]
        var trees: [String: String] = [:]
        var next = 0
    }

    private let state = Mutex(State())

    var labels: [String] { state.withLock { $0.created } }

    var commandNames: [String] { state.withLock { $0.commands.map { $0.first ?? "" } } }

    func run(_ arguments: [String], in directory: URL, environment: [String: String]) async -> (status: Int32, output: String) {
        state.withLock { state in
            state.commands.append(arguments)
            return Self.reply(to: arguments, state: &state)
        }
    }

    private static func reply(to arguments: [String], state: inout State) -> (status: Int32, output: String) {
        switch arguments.first {
        case "rev-parse":
            return revParse(arguments, state: state)
        case "write-tree":
            state.next += 1
            return (0, "tree\(state.next)\n")
        case "commit-tree":
            guard arguments.count >= 2, let marker = arguments.firstIndex(of: "-m") else { return (1, "") }
            let labelIndex = arguments.index(after: marker)
            guard labelIndex < arguments.endIndex else { return (1, "") }
            state.next += 1
            let id = "commit\(state.next)"
            let commit = Commit(
                id: id, tree: arguments[1], label: arguments[labelIndex],
                date: Date(timeIntervalSince1970: 1_700_000_000 + Double(state.next))
            )
            state.staged = commit
            state.trees[id] = arguments[1]
            state.created.append(commit.label)
            return (0, id + "\n")
        case "update-ref":
            guard arguments.count >= 3, let staged = state.staged, staged.id == arguments[2] else { return (1, "") }
            state.log[arguments[1], default: []].append(staged)
            state.latest[arguments[1]] = staged.id
            state.staged = nil
            return (0, "")
        case "log":
            let lines = (state.log[arguments.last ?? ""] ?? []).reversed().map { commit in
                "\(commit.id)\t\(Int(commit.date.timeIntervalSince1970))\t\(commit.label)"
            }
            return (0, lines.joined(separator: "\n"))
        default:
            return (0, "")
        }
    }

    private static func revParse(_ arguments: [String], state: State) -> (status: Int32, output: String) {
        guard let spec = arguments.last else { return (1, "") }
        if arguments.contains("--verify") {
            guard let id = state.latest[spec] else { return (1, "") }
            return (0, id + "\n")
        }
        let suffix = "^{tree}"
        guard spec.hasSuffix(suffix) else { return (1, "") }
        let id = String(spec.dropLast(suffix.count))
        guard let tree = state.trees[id] else { return (1, "") }
        return (0, tree + "\n")
    }
}
