import AppKit
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct WalyCapsuleTests {
    @Test func capsuleFollowsStateAndForegroundInteraction() {
        func layout(_ state: WalyState, chat: Bool = false, list: Bool = false, tasks: Bool = false) -> WalyCapsuleLayout {
            .init(state: state, chat: chat, list: list, hasItems: tasks)
        }
        for state in WalyState.allCases {
            let expected: WalyCapsuleLayout = switch state {
            case .summoned, .listening, .pointing: .listening
            case .thinking, .working: .working
            default: .idle
            }
            #expect(layout(state) == expected)
        }
        #expect(layout(.pointing, list: true, tasks: true) == .listening)
        #expect(layout(.working, chat: true, tasks: true) == .chat)
        #expect(layout(.resting, tasks: true) == .working)
        #expect(layout(.done, list: true, tasks: true) == .list)
        #expect(layout(.resting, list: true) == .idle)
    }

    @Test func transcriptGrowsThenFadesTheLeadingEdge() {
        typealias Transcript = WalyCapsuleLayout.Transcript
        let short = Transcript("Move", available: 1000)
        let medium = Transcript("Move the headline up", available: 1000)
        let long = Transcript(String(repeating: "Move the headline up ", count: 12), available: 1000)
        #expect(short.width == 304)
        #expect(medium.width > short.width)
        #expect(!medium.fadesLeadingEdge)
        #expect(long.width == 640)
        #expect(long.fadesLeadingEdge)
        #expect(Transcript("Move the headline up", available: 320).fadesLeadingEdge)
    }

    @Test func expandFreezesPartialAndSendsEditedDraftWithCircles() async {
        let listener = FakeListener()
        let waly = WalyController(listener: listener, cursor: { _ in })
        var sent: [String] = []
        var circles: [[CGPoint]] = []
        waly.onSend = { text, strokes in sent.append(text); circles = strokes }
        waly.tap()
        await waly.settle()
        listener.transcript = "Move this"
        waly.beginStroke(at: .zero)
        waly.extendStroke(to: CGPoint(x: 20, y: 20))
        waly.endStroke()
        waly.expandChat()
        listener.transcript = "Late partial"
        #expect(waly.chatOpen && !waly.state.isListening)
        #expect(listener.cancelled == 1)
        #expect(waly.draft == "Move this")
        #expect(sent.isEmpty)
        waly.draft += " up"
        waly.collapse()
        waly.expandChat()
        waly.sendDraft()
        await waly.settle()
        #expect(sent == ["Move this up"])
        #expect(circles == [[.zero, CGPoint(x: 20, y: 20)]])
        #expect(waly.draft.isEmpty)
        waly.say(.pill("Moved"))
        #expect(waly.messages.map(\.text) == ["Move this up", "Moved"])
        #expect(waly.messages.map(\.fromUser) == [true, false])
        waly.cancelAll()
        #expect(waly.messages.isEmpty)
    }

    @Test func workListTracksReplacementsProgressQueueAndCompletion() {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.beginPlanning(session: 1, request: "Draw home")
        waly.beginJob(session: 1, title: "Home", tool: "create_screen", targets: [], progress: "Home")
        waly.noteJobProgress(session: 1, "Drawing\nMore details", speak: false)
        waly.beginJob(session: 2, title: "Finished", tool: "done", targets: [], progress: "Ready")
        waly.beginPlanning(session: 3, request: "Change pricing")
        waly.jobs.enqueue(session: 3, title: "Pricing", tool: "edit_screen", targets: [])
        let items = WalyWorkItem.items(waly.jobs)
        #expect(items.map(\.title) == ["Home", "Pricing"])
        #expect(items.map(\.status) == ["Drawing", "Queued"])
        #expect(items.filter { !$0.waiting }.count == 1)
        waly.endJob(session: 1)
        #expect(WalyWorkItem.items(waly.jobs).map(\.id) == [3])
    }
}
