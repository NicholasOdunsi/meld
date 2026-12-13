import Foundation
import Observation
import OrionAppCore

/// Reads a linked site's code into flows, in the background. It sends the map prompt as a
/// read-only Build, answers read-only approvals the way the explain path does, parses the reply
/// and saves it through `saveSiteFlows`. The stream then brings the flows back, and Canvas swaps
/// the Star area for flow cards. It never touches Waly's setup bubble. A failure calls `onFailure`.
@MainActor
@Observable
final class SiteFlowMapper {
    enum Phase: Equatable { case reading, saving(pages: Int) }

    private(set) var phases: [String: Phase] = [:]
    @ObservationIgnored private var attempted: Set<String> = []
    @ObservationIgnored var onFailure: (@MainActor () -> Void)?
    @ObservationIgnored var pollInterval: Duration = .milliseconds(500)
    /// How long to wait for the sent map request to show up as a Star.
    @ObservationIgnored var starTimeout: Duration = .seconds(45)
    /// How long the map Build may take. Reading a big repo is slower than explaining it.
    @ObservationIgnored var settleTimeout: Duration = .seconds(600)
    /// How long "Reading your code… N pages" stays while the saved flows come back in the stream.
    @ObservationIgnored var arrivalTimeout: Duration = .seconds(30)

    func phase(for starID: String) -> Phase? { phases[starID.lowercased()] }

    static func statusText(_ phase: Phase?) -> String? {
        switch phase {
        case nil: nil
        case .reading: "Reading your code…"
        case .saving(let pages): "Reading your code… \(pages) \(pages == 1 ? "page" : "pages")"
        }
    }

    static func hasSiteFlows(_ stream: StreamSnapshot, starID: String) -> Bool {
        let star = starID.lowercased()
        return stream.flows.contains { $0.kind == .site && $0.starID?.lowercased() == star }
    }

    /// The first time this app session sees the Star's site on Canvas, if the Star has no map yet.
    func startIfNeeded(starID: String, frame: FrameModel) {
        let key = starID.lowercased()
        guard !attempted.contains(key), phases[key] == nil, let stream = frame.visibleStream,
              stream.buildCodeName != nil, !Self.hasSiteFlows(stream, starID: starID) else { return }
        attempted.insert(key)
        Task { await self.run(starID: starID, frame: frame, fresh: false) }
    }

    /// "Refresh map": always a new map Build.
    func refresh(starID: String, frame: FrameModel) {
        let key = starID.lowercased()
        guard phases[key] == nil else { return }
        attempted.insert(key)
        Task { await self.run(starID: starID, frame: frame, fresh: true) }
    }

    /// `fresh` false reuses an earlier map Build in this project (stuck ones excepted).
    func run(starID: String, frame: FrameModel, fresh: Bool) async {
        let key = starID.lowercased()
        guard phases[key] == nil, let stream = frame.visibleStream else { return }
        let room = stream.roomID
        phases[key] = .reading
        defer { phases[key] = nil }
        func current() -> Bool { !Task.isCancelled && frame.visibleStream?.roomID == room }
        let prompt = WalyDevelopment.mapFlowsPrompt

        var mapStar = fresh ? nil : WalyDevelopment.preparationStar(in: stream, prompt: prompt)
        if mapStar?.status == .stuck { mapStar = nil }
        if mapStar == nil {
            let known = Set(stream.messages.map(\.id))
            guard await frame.sendStream(prompt, provider: nil, model: nil, build: true) else {
                frame.errorMessage = nil
                return fail(current())
            }
            mapStar = await wait(for: starTimeout, while: current) {
                frame.visibleStream.flatMap { WalyDevelopment.preparationStar(in: $0, prompt: prompt, excluding: known) }
            }
        }
        guard let mapStarID = mapStar?.id else { return fail(current()) }

        var answered: Set<String> = []
        let finished = await wait(for: settleTimeout, while: current) { () -> StreamStar? in
            guard let star = frame.visibleStream?.stars.first(where: { $0.id == mapStarID }) else { return nil }
            if let approval = star.build?.approval {
                // Only steps that read files are answered for the person. Anything else ends the map.
                guard WalyApproval.read(approval.summary).isSafeToAutoApprove else { return star }
                if answered.insert(approval.id).inserted {
                    Task { @MainActor in
                        if await !frame.answerBuildApproval(starID: mapStarID, requestID: approval.id, approve: true) {
                            frame.errorMessage = nil
                        }
                    }
                }
                return nil
            }
            return star.status == .working ? nil : star
        }
        guard current() else { return }
        guard let finished, finished.status == .done, finished.build?.approval == nil,
              let plan = SiteFlowPlan.parse(reply: finished.build?.reply), let json = plan.wireJSON() else {
            return fail(true)
        }
        phases[key] = .saving(pages: plan.pageCount)
        guard await frame.saveSiteFlows(roomID: room, starID: starID, flowsJSON: json) else { return fail(current()) }
        _ = await wait(for: arrivalTimeout, while: current) { () -> Bool? in
            guard let stream = frame.visibleStream, Self.hasSiteFlows(stream, starID: starID) else { return nil }
            return true
        }
    }

    /// Only reports when the person is still in the room the map was for.
    private func fail(_ stillHere: Bool) {
        guard stillHere else { return }
        onFailure?()
    }

    private func wait<T>(for duration: Duration, while current: () -> Bool, read: () -> T?) async -> T? {
        let deadline = ContinuousClock.now + duration
        while current() && ContinuousClock.now < deadline {
            if let result = read() { return result }
            try? await Task.sleep(for: pollInterval)
        }
        return nil
    }
}
