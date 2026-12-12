import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// One checkpoint covers a burst of helper writes.
///
/// The first write, and the first write after 30 seconds with no writes, starts a burst.
/// Every write moves the timestamp, so edits that keep coming stay one checkpoint until they pause.
struct EditBurst: Sendable {
    static let quiet: TimeInterval = 30

    private var lastWrite: [String: Date] = [:]

    mutating func shouldSave(starID: String, now: Date) -> Bool {
        let previous = lastWrite[starID]
        lastWrite[starID] = now
        guard let previous else { return true }
        return now.timeIntervalSince(previous) >= Self.quiet
    }
}

enum CheckpointCopy {
    static let beforeEdit = "Before your edit"
    static let beforeBuild = "Before Orion's build"
    static let wentBack = "Went back. Your previous state is saved as a checkpoint."
    static let goBackTitle = "Go back to this checkpoint?"

    static func goBackMessage(at time: String) -> String {
        "Your app's files return to how they were at \(time). Orion saves where you are now first, so you can come back."
    }
}

enum CheckpointWhen {
    /// Short relative age, such as "2 min. ago". The same phrase is used in the list and the dialog.
    static func phrase(_ date: Date) -> String {
        date.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
    }
}

struct CheckpointPrompt: Equatable, Identifiable {
    let checkpoint: Checkpoint
    let time: String
    var id: String { checkpoint.id }
}

/// Saves a Star's worktree before an edit burst or a build, and puts the files back from History.
@MainActor
@Observable
final class CheckpointCoordinator {
    private(set) var revision = 0
    private(set) var notice: String?
    var prompt: CheckpointPrompt?

    @ObservationIgnored private let store: CheckpointStore
    @ObservationIgnored private let worktree: (String) -> URL?
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var burst = EditBurst()
    @ObservationIgnored private var noticeToken = 0

    init(store: CheckpointStore, worktree: @escaping (String) -> URL?, clock: @escaping () -> Date = { Date.now }) {
        self.store = store
        self.worktree = worktree
        self.clock = clock
    }

    func beforeEdit(_ starID: String) async {
        guard let root = worktree(starID) else { return }
        guard burst.shouldSave(starID: starID, now: clock()) else { return }
        await remember(CheckpointCopy.beforeEdit, starID: starID, worktree: root)
    }

    /// Skips the snapshot when the send has no Star or that Star has no worktree.
    func beforeBuild(_ starID: String?) async {
        guard let starID, let root = worktree(starID) else { return }
        await remember(CheckpointCopy.beforeBuild, starID: starID, worktree: root)
    }

    /// Newest first, as `git log` prints them.
    func list(starID: String) async -> [Checkpoint] {
        guard let root = worktree(starID) else { return [] }
        return await store.list(starID: starID, worktree: root)
    }

    func ask(_ checkpoint: Checkpoint, time: String, starID: String, locked: (String) -> String?) {
        guard locked(starID) == nil else { return }
        prompt = CheckpointPrompt(checkpoint: checkpoint, time: time)
    }

    func cancelGoBack() { prompt = nil }

    func confirmGoBack(editor: PreviewEditor, locked: (String) -> String?) async {
        guard let prompt, let starID = editor.starID, locked(starID) == nil else { return }
        let checkpoint = prompt.checkpoint
        self.prompt = nil
        _ = await restore(checkpoint, starID: starID, editor: editor, locked: locked)
    }

    @discardableResult
    func restore(
        _ checkpoint: Checkpoint,
        starID: String,
        editor: PreviewEditor,
        locked: (String) -> String?,
        reload: @escaping () -> Void = { PreviewPageRegistry.current?.reload() }
    ) async -> Bool {
        guard locked(starID) == nil, let root = worktree(starID) else { return false }
        let ok = await store.restore(checkpoint, starID: starID, worktree: root)
        guard ok else { return false }
        showNotice(CheckpointCopy.wentBack)
        reload()
        editor.clearHistory(for: starID)
        revision += 1
        return true
    }

    private func remember(_ label: String, starID: String, worktree: URL) async {
        _ = await store.save(label, starID: starID, worktree: worktree)
        revision += 1
    }

    private func showNotice(_ text: String) {
        noticeToken += 1
        notice = text
        let token = noticeToken
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, self.noticeToken == token else { return }
            self.notice = nil
        }
    }
}

/// Checkpoints for the Star being edited, newest first.
struct HistoryTab: View {
    let editor: PreviewEditor
    let checkpoints: CheckpointCoordinator
    let locked: (String) -> String?
    @State private var rows: [Checkpoint] = []

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xxs) {
            ForEach(rows, id: \.id) { row in
                HistoryRow(label: row.label, time: CheckpointWhen.phrase(row.date)) {
                    ask(row)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("History")
        .task(id: loadID) { await load() }
    }

    private var loadID: String { "\(editor.starID ?? "")-\(checkpoints.revision)" }

    private func load() async {
        guard let starID = editor.starID else {
            rows = []
            return
        }
        let listed = await checkpoints.list(starID: starID)
        guard !Task.isCancelled else { return }
        rows = listed
    }

    private func ask(_ row: Checkpoint) {
        guard let starID = editor.starID else { return }
        checkpoints.ask(row, time: CheckpointWhen.phrase(row.date), starID: starID, locked: locked)
    }
}

/// The confirm step and the "went back" pill, drawn over the canvas.
struct CheckpointChrome: View {
    let checkpoints: CheckpointCoordinator
    let editor: PreviewEditor
    let locked: (String) -> String?

    var body: some View {
        ZStack {
            if let prompt = checkpoints.prompt {
                CheckpointGoBackCover(time: prompt.time, cancel: { checkpoints.cancelGoBack() }) {
                    Task { await checkpoints.confirmGoBack(editor: editor, locked: locked) }
                }
            }
            if let notice = checkpoints.notice {
                VStack {
                    CheckpointNotice(text: notice)
                        .padding(.top, OrionSpacing.lg)
                        .padding(.horizontal, OrionSpacing.lg)
                    Spacer()
                }
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(checkpoints.prompt != nil)
    }
}

struct CheckpointGoBackDialog: View {
    let time: String
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        OrionDialog(
            title: Text(CheckpointCopy.goBackTitle),
            message: Text(CheckpointCopy.goBackMessage(at: time)),
            actionTitle: "Go back",
            onCancel: cancel,
            onConfirm: confirm
        ) {
            EmptyView()
        }
    }
}

private struct CheckpointGoBackCover: View {
    let time: String
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.25)
                .ignoresSafeArea()
                .contentShape(.rect)
                .onTapGesture {}
                .accessibilityHidden(true)
            CheckpointGoBackDialog(time: time, cancel: cancel, confirm: confirm)
        }
    }
}

private struct CheckpointNotice: View {
    let text: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(text)
            .font(OrionFont.ui(size: 13))
            .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .frame(maxWidth: OrionSpacing.xxl * 9)
            .padding(.horizontal, OrionSpacing.md)
            .padding(.vertical, OrionSpacing.xs)
            .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .capsule)
    }
}

private struct HistoryRow: View {
    let label: String
    let time: String
    let goBack: () -> Void
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: goBack) {
            HStack(alignment: .firstTextBaseline, spacing: OrionSpacing.xs) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(label)
                        .font(OrionFont.ui(size: 13))
                        .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                    Text(time)
                        .font(OrionFont.ui(size: 12))
                        .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if hovered {
                    Text("Go back")
                        .font(OrionFont.ui(size: 12, weight: .semibold))
                        .foregroundStyle(OrionColorRole.accent.resolve(in: scheme))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, OrionSpacing.xs)
            .padding(.vertical, OrionSpacing.xxs)
            .background(
                hovered ? OrionColorRole.surfaceStrong.resolve(in: scheme) : Color.clear,
                in: .rect(cornerRadius: OrionRadius.small)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel("Go back, \(label), \(time)")
    }
}
