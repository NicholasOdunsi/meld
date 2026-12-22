import AppKit
import OrionAppCore
import SwiftUI
import Testing
@testable import Orion

@MainActor
@Suite(.serialized)
struct WalyRound2Motion {
    private func show(_ waly: WalyController) -> NSWindow {
        let main = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: WalyPanelAnchor(controller: waly, isActive: { true }).frame(width: 10, height: 10))
        host.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        if main.contentView == nil { main.contentView = NSView() }
        main.contentView?.addSubview(host)
        main.orderFrontRegardless()
        return main
    }
    private var panel: NSWindow? { NSApplication.shared.windows.last { $0 is WalyPanelAnchor.Panel && $0.isVisible } }

    /// Rows of the window that are empty above the capsule, and whether its top or sides are cut.
    private func measure(_ name: String?, _ dir: URL?) throws -> String {
        let panel = try #require(panel), view = try #require(panel.contentView)
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        if let name, let dir { try rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png")) }
        let scale = CGFloat(rep.pixelsHigh) / view.bounds.height
        var top = -1
        for y in 0..<rep.pixelsHigh where top < 0 {
            if (rep.colorAt(x: rep.pixelsWide / 2, y: y)?.alphaComponent ?? 0) > 0.5 { top = y }
        }
        let corner = (rep.colorAt(x: 1, y: 1)?.alphaComponent ?? 0) > 0.5
        return "\(Int(panel.frame.width))x\(Int(panel.frame.height)) gap=\(Int(CGFloat(top) / scale)) squareCorner=\(corner)"
    }

    @Test func openFrames() async throws {
        let dir = ProcessInfo.processInfo.environment["WALY_CAPSULE_SNAPSHOTS"].map { URL(fileURLWithPath: $0) }
        for round in 0..<3 {
            let waly = WalyController(listener: FakeListener(), cursor: { _ in })
            waly.draft = "Move the headline up"
            let main = show(waly)
            try await Task.sleep(for: .milliseconds(900))
            func run(_ kind: String) async throws {
                let began = ContinuousClock.now
                var log: [String] = []
                var index = 0
                while ContinuousClock.now - began < .milliseconds(850) {
                    try await Task.sleep(for: .milliseconds(35))
                    let ms = (ContinuousClock.now - began).components.attoseconds / 1_000_000_000_000_000
                    log.append("\(ms)ms \(try measure(round == 0 ? "\(kind)-\(index)" : nil, dir))")
                    index += 1
                }
                print("R2M \(kind) round \(round): " + log.joined(separator: " | "))
            }
            await waly.expandChat(); try await run("mopen")
            waly.collapse(); try await run("mclose")
            main.contentView = NSView(); main.close()
        }
    }

    @Test func workingIsNotClipped() async throws {
        let dir = ProcessInfo.processInfo.environment["WALY_CAPSULE_SNAPSHOTS"].map { URL(fileURLWithPath: $0) }
        for (index, startsWorking) in [true, false, true, false].enumerated() {
            let waly = WalyController(listener: FakeListener(), cursor: { _ in })
            func work() {
                waly.apply(.tap); waly.apply(.tap); waly.apply(.working)
                waly.beginJob(session: 0, title: "Home page", tool: "edit_screen", targets: [], progress: "Editing")
            }
            if startsWorking { work() }
            let main = show(waly)
            try await Task.sleep(for: .milliseconds(700))
            if !startsWorking { work() }
            var log: [String] = []
            for step in 0..<6 {
                try await Task.sleep(for: .milliseconds(400))
                log.append(try measure(step == 5 ? "working-\(index)" : nil, dir))
            }
            print("R2M working \(startsWorking ? "from the start" : "after idle"), every 400 ms (needs 208x92): \(log)")
            main.contentView = NSView(); main.close()
        }
    }
}
