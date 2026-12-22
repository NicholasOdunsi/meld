import AppKit
import OrionAppCore
import SwiftUI
import Testing
@testable import Orion

@MainActor
struct WalyRound2Reopen {
    /// The panel is rebuilt while the chat is open, as after closing a dialog (WorkspaceScreen.swift:90).
    @Test func rebuiltWithChatOpen() async throws {
        guard let root = ProcessInfo.processInfo.environment["WALY_CAPSULE_SNAPSHOTS"] else { return }
        let dir = URL(fileURLWithPath: root)
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.say(.init(text: "Would you like me to design a screen on Canvas?", style: .bubble))
        await waly.expandChat()
        let main = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: WalyPanelAnchor(controller: waly, isActive: { true }).frame(width: 10, height: 10))
        host.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        if main.contentView == nil { main.contentView = NSView() }
        main.contentView?.addSubview(host)
        main.orderFrontRegardless()
        var sizes: [String] = []
        var panel: NSWindow?
        for _ in 0..<10 {
            try await Task.sleep(for: .milliseconds(250))
            let shown = NSApplication.shared.windows.filter { $0 is WalyPanelAnchor.Panel && $0.isVisible }
            panel = shown.last
            sizes.append("\(shown.count):\(Int(panel?.frame.width ?? 0))x\(Int(panel?.frame.height ?? 0))")
        }
        print("R2B rebuilt with chat open: windows:size every 250 ms=\(sizes)")
        func save(_ name: String) throws {
            let view = try #require(panel?.contentView)
            let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            try #require(rep.representation(using: .png, properties: [:])).write(to: dir.appendingPathComponent("\(name).png"))
        }
        try save("rebuilt-chat")
        waly.collapse()
        try await Task.sleep(for: .seconds(1))
        await waly.expandChat()
        waly.prompt = .init(message: "", acceptTitle: "Design a screen", declineTitle: "Just answer", accept: {}, decline: {})
        try await Task.sleep(for: .seconds(1.5))
        print("R2B opened normally with a question: \(panel?.frame.size ?? .zero)")
        try save("question-in-chat")
        let text = String(repeating: "I looked at the pricing page and there are several ways to do this. ", count: 14) + "Which one do you want?"
        let box = (text as NSString).boundingRect(with: CGSize(width: 320, height: 10_000), options: [.usesLineFragmentOrigin],
                                                  attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .medium)])
        print("R2B a \(text.count)-character question needs \(Int(box.height) + 72) pt; screen is \(Int(NSScreen.main?.visibleFrame.height ?? 0)) pt")
        waly.collapse(); main.contentView = NSView(); main.close()
    }
}
