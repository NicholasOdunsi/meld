import AppKit
import ObjectiveC
import Observation
import OrionAppCore
import SwiftUI
import Testing
@testable import Orion

@MainActor @Observable
private final class LiveListener: WalyListening {
    var transcript = ""
    var isPreparing = false
    func start() async throws(WalyListenerFailure) {}
    func stop() async -> String { transcript }
    func cancel() {}
}

@MainActor private var keyRequests = 0
@MainActor private var ticks = 0

private struct Ticker: View {
    let paused: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: paused)) { tick in
            let _ = ticks += 1
            Text(verbatim: "\(tick.date.timeIntervalSince1970)").frame(width: 200)
        }
    }
}

@MainActor
@Suite(.serialized)
struct WalyReviewProbes2 {
    private func note(_ line: String) { print("PROBE2 \(line)") }

    private func cpu() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    private func cost(_ name: String, _ view: some View) async throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 210, height: 58), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        try await Task.sleep(for: .seconds(1))
        ticks = 0
        let start = cpu()
        try await Task.sleep(for: .seconds(4))
        note(String(format: "cpu %@: %.1f%% of a core, ticks/s=%.0f", name, (cpu() - start) / 4 * 100, Double(ticks) / 4))
        window.contentView = nil
        window.close()
    }

    @Test func a_cost() async throws {
        try await cost("empty window", Color.black)
        try await cost("plain 30 fps timeline", Ticker(paused: false))
        try await cost("Bloom idle", Bloom(expression: .idle).frame(width: 44, height: 44))
        try await cost("Bloom idle paused", Bloom(expression: .idle, paused: true).frame(width: 44, height: 44))
        try await cost("idle capsule", WalyCapsule(controller: WalyController(listener: LiveListener(), cursor: { _ in }), available: 1200).fixedSize())
    }

    @Test func b_panel() async throws {
        let main = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        let listener = LiveListener()
        let waly = WalyController(listener: listener, cursor: { _ in })
        let host = NSHostingView(rootView: WalyPanelAnchor(controller: waly, isActive: { true }).frame(width: 10, height: 10))
        host.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        if main.contentView == nil { main.contentView = NSView() }
        main.contentView?.addSubview(host)
        main.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(500))
        let panel = try #require(NSApplication.shared.windows.first { $0 is WalyPanelAnchor.Panel && $0.isVisible })
        waly.tap(); await waly.settle()
        var widths: [Int] = []
        for word in "Include the latest feedback from design and highlight the three biggest changes since our last review".split(separator: " ") {
            listener.transcript += (listener.transcript.isEmpty ? "" : " ") + word
            try await Task.sleep(for: .milliseconds(120))
            widths.append(Int(panel.frame.width))
        }
        note("panel width per word=\(widths) midX=\(panel.frame.midX) top=\(panel.frame.maxY)")

        await waly.expandChat()
        try await Task.sleep(for: .milliseconds(900))
        let selector = #selector(NSWindow.makeKey)
        let block: @convention(block) (AnyObject) -> Void = { _ in MainActor.assumeIsolated { keyRequests += 1 } }
        class_replaceMethod(type(of: panel), selector, imp_implementationWithBlock(block), "v@:")
        keyRequests = 0
        NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: main)
        note("chat open, user returns to the workspace window: panel asked for the keyboard \(keyRequests) time(s)")

        // Collapse from chat: does the window shrink before the content does?
        waly.collapse()
        let dir = ProcessInfo.processInfo.environment["WALY_CAPSULE_SNAPSHOTS"].map { URL(fileURLWithPath: $0) }
        let began = ContinuousClock.now
        for step in 0..<6 {
            try await Task.sleep(for: .milliseconds(50))
            let view = try #require(panel.contentView)
            note("collapse t=\(ContinuousClock.now - began) window=\(Int(panel.frame.width))x\(Int(panel.frame.height))")
            if let dir, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("collapse-\(step).png"))
            }
        }
        waly.cancelAll()
        main.close()
    }
}
