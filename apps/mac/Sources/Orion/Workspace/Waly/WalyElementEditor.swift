import Foundation
import OrionAppCore

/// Applies one voice edit to the first circled page element, or hands the words to Orion.
@MainActor
enum WalyElementEditor {
    /// One circle, in the order they were drawn. A move uses the second circle as the destination.
    struct Mark: Equatable, Sendable {
        var thing: CircledThing
        var taskID: String?
        var live: Bool
        var pageID: String?

        var target: WalyTarget? {
            guard let pageID, case .pageElement(let path, _) = thing.kind else { return nil }
            return .page(id: pageID, path: path)
        }
    }

    enum Outcome: Equatable, Sendable {
        case done
        case refused(String)
        case fallback
    }

    struct ClassList: Equatable, Sendable {
        var names: [String]
        var reason: String?
    }

    /// `run` answers nil's opposite: `.done` when the preview editor wrote one undo step.
    struct Runner {
        var lockReason: (String) -> String?
        var select: ([Int]) async -> PreviewSource?
        var run: (PreviewRequest) async -> Outcome
        var classes: () async -> ClassList
        var tweak: (_ field: String, _ value: String) async -> Outcome
    }

    static let askOrion = "Want me to ask Orion to do it instead?"

    static func apply(_ edit: WalyElementEdit, marks: [Mark], runner: Runner) async -> Outcome {
        guard let target = marks.first(where: { pagePath($0.thing) != nil }),
              let path = pagePath(target.thing) else { return .fallback }
        if let taskID = target.taskID {
            if let reason = runner.lockReason(taskID) { return .refused(reason) }
            return await applyBuild(edit, path: path, taskID: taskID, marks: marks, runner: runner)
        }
        if target.live { return await applyLive(edit, runner: runner) }
        return .fallback
    }

    static func perform(_ edit: WalyElementEdit, marks: [Mark], session: Int, frame: FrameModel, model: WorkspaceModel,
                        waly: WalyController, reports: Bool = true,
                        describe: @escaping @MainActor (Int) async -> Void) async {
        if waly.ownsFigure(session) {
            waly.target = marks.compactMap(\.target).first
            waly.apply(.working)
        }
        let outcome = await apply(edit, marks: marks, runner: runner(frame: frame, marks: marks))
        // A removed node's old path may now address an unrelated sibling.
        if outcome == .done, waly.ownsFigure(session) {
            if edit.kind == .remove { waly.target = nil }
            if edit.kind == .move, let position = edit.position, marks.count > 1,
               let source = marks.first(where: { pagePath($0.thing) != nil }) {
                waly.target = movedTarget(from: source, to: marks[1], position: position)
            }
        }
        await finish(outcome, session: session, model: model, waly: waly, reports: reports, describe: describe)
    }

    /// Removing the source shifts every later sibling and its descendants.
    /// Resolve inside-end against the refreshed DOM because the child count can change.
    static func movedTarget(from source: Mark, to destination: Mark, position: WalyElementEdit.Position) -> WalyTarget? {
        guard let id = destination.pageID, let path = pagePath(source.thing), let index = path.last,
              var target = pagePath(destination.thing), !target.isEmpty, !target.starts(with: path) else { return nil }
        let parent = path.dropLast()
        if target.starts(with: parent), target.count > parent.count, target[parent.count] > index {
            target[parent.count] -= 1
        }
        switch position {
        case .before: break
        case .after: target[target.count - 1] += 1
        case .insideStart: target.append(0)
        case .insideEnd: return .page(id: id, path: target, lastChild: true)
        }
        return .page(id: id, path: target)
    }

    static func finish(_ outcome: Outcome, session: Int, model: WorkspaceModel, waly: WalyController,
                       reports: Bool = true, describe: @escaping @MainActor (Int) async -> Void) async {
        // An earlier session is a job that kept going after a new summon; a later one was never started.
        guard !waly.isStopped(session), session <= waly.session else { return }
        switch outcome {
        case .done:
            guard reports else { return }
            model.walyQuestion = nil
            waly.clearPrompt()
            waly.finishRequest(session: session, result: WalyResultMessage(text: "Done", focus: .none),
                               allowDone: waly.ownsFigure(session))
        case .refused(let reason):
            let ask = WorkspaceModel.WalyQuestion(
                message: askOrion, button: "Yes", decline: "No",
                accept: { next in await describe(next) },
                answer: { [weak waly] _ in waly?.cancel() }
            )
            if waly.ownsFigure(session) { waly.say(.init(text: reason, style: .bubble)) }
            WorkspaceScreen.offer(ask, model: model, waly: waly, session: session)
        case .fallback:
            await describe(session)
        }
    }

    private static func applyBuild(_ edit: WalyElementEdit, path: [Int], taskID: String, marks: [Mark], runner: Runner) async -> Outcome {
        switch edit.kind {
        case .remove:
            guard await runner.select(path) != nil else { return .fallback }
            return await runner.run(.remove)
        case .insert:
            // The helper adds after an element or at the end inside it, and refuses any other
            // position as "not-found". Before and inside-start go to Orion instead.
            let position = edit.position ?? .after
            guard let snippet = edit.snippet, position == .after || position == .insideEnd else { return .fallback }
            guard await runner.select(path) != nil else { return .fallback }
            return await runner.run(.insert(snippet: snippet.rawValue, position: position.rawValue))
        case .move:
            guard let position = edit.position, marks.count > 1 else { return .fallback }
            let destination = marks[1]
            guard destination.taskID?.lowercased() == taskID.lowercased(), !destination.live,
                  let destPath = pagePath(destination.thing), destPath != path else { return .fallback }
            guard let target = await runner.select(destPath), await runner.select(path) != nil else { return .fallback }
            return await runner.run(.move(target: target, position: position.rawValue))
        case .text, .color, .backgroundColor, .fontSize:
            guard let value = edit.value, await runner.select(path) != nil else { return .fallback }
            return await runner.run(.tweak(field: edit.kind.rawValue, value: value, index: nil))
        case .addClasses, .removeClasses:
            guard let value = edit.value, await runner.select(path) != nil else { return .fallback }
            let read = await runner.classes()
            if let reason = read.reason { return .refused(reason) }
            let names = edit.kind == .addClasses ? adding(read.names, value) : removing(read.names, value)
            return await runner.run(.setClasses(names))
        }
    }

    private static func applyLive(_ edit: WalyElementEdit, runner: Runner) async -> Outcome {
        switch edit.kind {
        case .text, .color, .backgroundColor, .fontSize:
            guard let value = edit.value else { return .fallback }
            return await runner.tweak(edit.kind.rawValue, value)
        case .remove, .insert, .move, .addClasses, .removeClasses:
            return .fallback
        }
    }

    private static func runner(frame: FrameModel, marks: [Mark]) -> Runner {
        Runner(
            lockReason: { frame.previewEditLockReason($0) },
            select: { path in await select(path, on: frame, marks: marks) },
            run: { request in await run(request, on: frame) },
            classes: { await readClasses(on: frame) },
            tweak: { field, value in await tweakLive(field, value, marks: marks) }
        )
    }

    /// Turns the Build preview's edit mode on, then selects `path` so the following write uses that element.
    private static func select(_ path: [Int], on frame: FrameModel, marks: [Mark]) async -> PreviewSource? {
        guard let taskID = marks.first(where: { pagePath($0.thing) != nil })?.taskID else { return nil }
        let editor = frame.previewEditor
        if editor.starID != taskID {
            editor.toggle(taskID)
            // The page only posts the pick once SwiftUI has turned editing on.
            try? await Task.sleep(for: .milliseconds(80))
        }
        return await editor.source(forPath: path)
    }

    /// One `handle` call. A write bumps `writeEvent` and is the only undo step for this voice edit.
    private static func run(_ request: PreviewRequest, on frame: FrameModel) async -> Outcome {
        let editor = frame.previewEditor
        let before = editor.writeEvent
        await editor.handle(request)
        if editor.writeEvent != before { return .done }
        if let locked = editor.selection?.locked, !locked.isEmpty { return .refused(locked) }
        if let reason = editor.selection?.reason, !reason.isEmpty { return .refused(reason) }
        if let notice = StyleNotice.message(for: editor.classReason) { return .refused(notice) }
        return .fallback
    }

    /// Reading classes does not write the file. The following `setClasses` is the undo step.
    private static func readClasses(on frame: FrameModel) async -> ClassList {
        let editor = frame.previewEditor
        await editor.handle(.classes)
        if let notice = StyleNotice.message(for: editor.classReason) {
            return ClassList(names: [], reason: notice)
        }
        if editor.classReason != nil {
            return ClassList(names: [], reason: "Orion can't change these classes directly. Describe the change instead.")
        }
        return ClassList(names: editor.classNames, reason: nil)
    }

    private static func tweakLive(_ field: String, _ value: String, marks: [Mark]) async -> Outcome {
        guard let session = LiveScreenRegistry.current,
              let target = marks.first(where: { pagePath($0.thing) != nil }),
              let src = pageSource(target.thing), !src.isEmpty else { return .fallback }
        session.usingIt = false
        session.receive(.picked(src: src, label: String(target.thing.description.prefix(100)), epoch: Int.max))
        await session.settled()
        guard session.picked?.src == src, session.editable else { return .fallback }
        switch await session.tweak(field: field, value: value, index: nil) {
        case .applied: return .done
        case .refused(let reason): return .refused(reason)
        case .skipped: return .fallback
        }
    }

    private static func pagePath(_ thing: CircledThing) -> [Int]? {
        if case .pageElement(let path, _) = thing.kind { path } else { nil }
    }

    private static func pageSource(_ thing: CircledThing) -> String? {
        if case .pageElement(_, let src) = thing.kind { src } else { nil }
    }

    private static func classTokens(_ value: String) -> [String] {
        value.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func adding(_ existing: [String], _ value: String) -> [String] {
        var names = existing
        for name in classTokens(value) where !names.contains(name) { names.append(name) }
        return names
    }

    private static func removing(_ existing: [String], _ value: String) -> [String] {
        let dropped = Set(classTokens(value))
        return existing.filter { !dropped.contains($0) }
    }
}
