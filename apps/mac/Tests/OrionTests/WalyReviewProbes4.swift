import AppKit
import OrionAppCore
import SwiftUI
import Testing
@testable import Orion

@MainActor
struct WalyReviewProbes4 {
    @Test func openAndCloseFrames() async throws {
        guard let root = ProcessInfo.processInfo.environment["WALY_CAPSULE_SNAPSHOTS"] else { return }
        let dir = URL(fileURLWithPath: root)
        let main = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.draft = "Move the headline up"
        let host = NSHostingView(rootView: WalyPanelAnchor(controller: waly, isActive: { true }).frame(width: 10, height: 10))
        host.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        if main.contentView == nil { main.contentView = NSView() }
        main.contentView?.addSubview(host)
        main.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(600))
        let panel = try #require(NSApplication.shared.windows.first { $0 is WalyPanelAnchor.Panel && $0.isVisible })
        func frames(_ name: String) async throws {
            let began = ContinuousClock.now
            for step in 0..<7 {
                try await Task.sleep(for: .milliseconds(45))
                let view = try #require(panel.contentView)
                let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name)-\(step).png"))
                print("PROBE4 \(name)-\(step) t=\(ContinuousClock.now - began) window=\(panel.frame.size)")
            }
        }
        await waly.expandChat(); try await frames("open")
        try await Task.sleep(for: .milliseconds(600))
        waly.collapse(); try await frames("close")
        main.close()
    }
}
