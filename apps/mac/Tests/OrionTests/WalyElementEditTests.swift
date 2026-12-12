import Foundation
import Testing
@testable import Orion
@testable import OrionAppCore

@MainActor
struct WalyElementEditTests {
    @Test func aBuildPreviewMapsEachKindToOnePreviewRequest() async {
        let page = mark(path: [1, 0], taskID: "star")
        let cases: [(WalyElementEdit, PreviewRequest)] = [
            (.init(kind: .remove), .remove),
            (.init(kind: .insert, snippet: .button, position: .insideEnd), .insert(snippet: "button", position: "inside-end")),
            (.init(kind: .text, value: "Hello"), .tweak(field: "text", value: "Hello", index: nil)),
            (.init(kind: .color, value: "#ef4444"), .tweak(field: "color", value: "#ef4444", index: nil)),
            (.init(kind: .backgroundColor, value: "#ffffff"), .tweak(field: "backgroundColor", value: "#ffffff", index: nil)),
            (.init(kind: .fontSize, value: "16"), .tweak(field: "fontSize", value: "16", index: nil)),
            (.init(kind: .insert, snippet: .text), .insert(snippet: "text", position: "after")),
        ]
        for (edit, request) in cases {
            let fake = FakeEditRunner()
            let outcome = await WalyElementEditor.apply(edit, marks: [page], runner: fake.runner())
            #expect(outcome == .done)
            #expect(fake.requests == [request])
            #expect(fake.selected == [[1, 0]])
        }
    }

    @Test func anInsertTheHelperCannotPlaceGoesToOrion() async {
        // The helper only adds after an element or at the end inside it. Anything else would be
        // refused as if the element were missing, so Orion gets the words instead.
        for position in [WalyElementEdit.Position.before, .insideStart] {
            let fake = FakeEditRunner()
            let outcome = await WalyElementEditor.apply(
                .init(kind: .insert, snippet: .button, position: position),
                marks: [mark(path: [1, 0], taskID: "star")], runner: fake.runner()
            )
            #expect(outcome == .fallback)
            #expect(fake.requests.isEmpty)
            #expect(fake.selected.isEmpty)
        }
    }

    @Test func aMoveSelectsTheDestinationThenTheElement() async {
        let fake = FakeEditRunner()
        let outcome = await WalyElementEditor.apply(
            .init(kind: .move, position: .after),
            marks: [mark(path: [1, 0], taskID: "star"), mark(path: [4, 2], taskID: "star")],
            runner: fake.runner()
        )
        #expect(outcome == .done)
        #expect(fake.selected == [[4, 2], [1, 0]])
        #expect(fake.requests == [.move(target: PreviewSource(file: "app/page.tsx", line: 4, column: 2), position: "after")])
    }

    @Test func addAndRemoveClassesBecomeOneSetClasses() async {
        let page = mark(path: [2], taskID: "star")
        let add = FakeEditRunner()
        add.classList = .init(names: ["px-2", "text-sm"], reason: nil)
        let added = await WalyElementEditor.apply(.init(kind: .addClasses, value: "bg-red-500 px-2"), marks: [page], runner: add.runner())
        #expect(added == .done)
        #expect(add.classReads == 1)
        #expect(add.requests == [.setClasses(["px-2", "text-sm", "bg-red-500"])])

        let remove = FakeEditRunner()
        remove.classList = .init(names: ["px-2", "text-sm"], reason: nil)
        let removed = await WalyElementEditor.apply(.init(kind: .removeClasses, value: "px-2"), marks: [page], runner: remove.runner())
        #expect(removed == .done)
        #expect(remove.requests == [.setClasses(["text-sm"])])
    }

    @Test func aClassReadRefusalDoesNotWrite() async {
        let fake = FakeEditRunner()
        fake.classList = .init(names: [], reason: StyleNotice.notLiteral)
        let outcome = await WalyElementEditor.apply(
            .init(kind: .addClasses, value: "bg-red-500"), marks: [mark(path: [1], taskID: "star")], runner: fake.runner()
        )
        #expect(outcome == .refused(StyleNotice.notLiteral))
        #expect(fake.requests.isEmpty)
    }

    @Test func aRunningBuildRefusesBeforeSelecting() async {
        let fake = FakeEditRunner()
        fake.lock = "This Star is still building. Edit once it finishes."
        let outcome = await WalyElementEditor.apply(
            .init(kind: .color, value: "#ef4444"), marks: [mark(path: [1], taskID: "star-9")], runner: fake.runner()
        )
        #expect(outcome == .refused("This Star is still building. Edit once it finishes."))
        #expect(fake.lockedIDs == ["star-9"])
        #expect(fake.selected.isEmpty)
        #expect(fake.requests.isEmpty)
    }

    @Test func aRefusedPreviewOpKeepsTheReason() async {
        let fake = FakeEditRunner()
        fake.effect = .refused("That part is built by code, so it can't be moved here.")
        let outcome = await WalyElementEditor.apply(
            .init(kind: .move, position: .after),
            marks: [mark(path: [1], taskID: "star"), mark(path: [2], taskID: "star")],
            runner: fake.runner()
        )
        #expect(outcome == .refused("That part is built by code, so it can't be moved here."))
        #expect(fake.requests.count == 1)
    }

    @Test func missingElementsShapesAndRefusedMovesFallBack() async {
        let shape = WalyElementEditor.Mark(thing: CircledThing(kind: .shape(id: "r"), description: "a rectangle"), taskID: nil, live: false)
        let screen = WalyElementEditor.Mark(thing: CircledThing(kind: .screen(id: "ds-1"), description: "the screen"), taskID: nil, live: false)
        let orphan = mark(path: [1], taskID: nil)
        let cases: [(WalyElementEdit, [WalyElementEditor.Mark])] = [
            (.init(kind: .color, value: "#ef4444"), []),
            (.init(kind: .remove), [shape]),
            (.init(kind: .text, value: "Hi"), [screen]),
            (.init(kind: .color, value: "#ef4444"), [orphan]),
            (.init(kind: .move, position: .before), [mark(path: [1], taskID: "star")]),
            (.init(kind: .move, position: .after), [mark(path: [1], taskID: "star"), shape]),
            (.init(kind: .move, position: .after), [mark(path: [1], taskID: "star"), mark(path: [2], taskID: "other")]),
        ]
        for (edit, marks) in cases {
            let fake = FakeEditRunner()
            let outcome = await WalyElementEditor.apply(edit, marks: marks, runner: fake.runner())
            #expect(outcome == .fallback)
            #expect(fake.requests.isEmpty)
        }
    }

    @Test func aLiveScreenTweaksTextAndColourOnly() async {
        let page = WalyElementEditor.Mark(
            thing: CircledThing(kind: .pageElement(path: [3], src: "App.tsx:1:4"), description: "button “Save”"),
            taskID: nil, live: true
        )
        let tweaks: [WalyElementEdit] = [
            .init(kind: .text, value: "Save"),
            .init(kind: .color, value: "#ef4444"),
            .init(kind: .backgroundColor, value: "#111111"),
            .init(kind: .fontSize, value: "18"),
        ]
        for edit in tweaks {
            let fake = FakeEditRunner()
            let outcome = await WalyElementEditor.apply(edit, marks: [page], runner: fake.runner())
            #expect(outcome == .done)
            #expect(fake.tweaks.count == 1)
            #expect(fake.tweaks.first?.0 == edit.kind.rawValue)
            #expect(fake.tweaks.first?.1 == edit.value)
            #expect(fake.requests.isEmpty)
        }
        for edit in [WalyElementEdit(kind: .remove), .init(kind: .insert, snippet: .box, position: .after),
                     .init(kind: .move, position: .after), .init(kind: .addClasses, value: "px-2")] {
            let fake = FakeEditRunner()
            let outcome = await WalyElementEditor.apply(edit, marks: [page, page], runner: fake.runner())
            #expect(outcome == .fallback)
            #expect(fake.tweaks.isEmpty)
        }
    }

    @Test func aLiveRefusalUsesTheRunnerReason() async {
        let fake = FakeEditRunner()
        fake.effect = .refused("This value comes from code, so Orion can't change it directly. Describe the change instead.")
        let page = WalyElementEditor.Mark(
            thing: CircledThing(kind: .pageElement(path: [1], src: "App.tsx:1:1"), description: "p"),
            taskID: nil, live: true
        )
        let outcome = await WalyElementEditor.apply(.init(kind: .color, value: "#ef4444"), marks: [page], runner: fake.runner())
        #expect(outcome == .refused("This value comes from code, so Orion can't change it directly. Describe the change instead."))
    }

    @Test func successSaysDoneAndARefusalAsksBeforeDescribing() async {
        let model = WorkspaceModel()
        let waly = WalyController(listener: FakeListener())
        waly.apply(.tap)
        waly.apply(.tap)
        var described: [Int] = []
        await WalyElementEditor.finish(.done, session: waly.session, model: model, waly: waly) { described.append($0) }
        #expect(waly.reply == .pill("Done"))
        #expect(waly.state == .done)
        #expect(described.isEmpty)

        waly.apply(.tap)
        waly.apply(.tap)
        let reason = "That part is built by code, so it can't be moved here."
        await WalyElementEditor.finish(.refused(reason), session: waly.session, model: model, waly: waly) { described.append($0) }
        #expect(waly.reply == .init(text: reason, style: .bubble))
        #expect(model.walyQuestion?.message == "Want me to ask Orion to do it instead?")
        #expect(model.walyQuestion?.button == "Yes")
        #expect(model.walyQuestion?.decline == "No")
        #expect(described.isEmpty)
        await model.walyQuestion?.accept(4)
        #expect(described == [4])
        await model.walyQuestion?.answer(0)
        #expect(waly.state == .resting)

        described = []
        waly.apply(.tap)
        waly.apply(.tap)
        await WalyElementEditor.finish(.fallback, session: waly.session, model: model, waly: waly) { described.append($0) }
        #expect(described == [waly.session])
        described = []
        await WalyElementEditor.finish(.fallback, session: waly.session + 1, model: model, waly: waly) { described.append($0) }
        #expect(described.isEmpty)
    }

    private func mark(path: [Int], taskID: String?) -> WalyElementEditor.Mark {
        WalyElementEditor.Mark(
            thing: CircledThing(kind: .pageElement(path: path, src: nil), description: "button"),
            taskID: taskID, live: false
        )
    }
}

@MainActor
private final class FakeEditRunner {
    var requests: [PreviewRequest] = []
    var selected: [[Int]] = []
    var tweaks: [(String, String)] = []
    var lockedIDs: [String] = []
    var classReads = 0
    var classList = WalyElementEditor.ClassList(names: [], reason: nil)
    var effect: WalyElementEditor.Outcome = .done
    var lock: String?
    var allowSelect = true

    func runner() -> WalyElementEditor.Runner {
        WalyElementEditor.Runner(
            lockReason: { [self] task in
                lockedIDs.append(task)
                return lock
            },
            select: { [self] path in
                guard allowSelect else { return nil }
                selected.append(path)
                return PreviewSource(file: "app/page.tsx", line: path.first ?? 0, column: path.last ?? 0)
            },
            run: { [self] request in
                requests.append(request)
                return effect
            },
            classes: { [self] in
                classReads += 1
                return classList
            },
            tweak: { [self] field, value in
                tweaks.append((field, value))
                return effect
            }
        )
    }
}
