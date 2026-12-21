import AppKit
import OrionAppCore

struct WalyWorkItem: Identifiable, Equatable {
    let id: Int
    let title: String
    let status: String
    let tool: String
    let waiting: Bool

    static func items(_ jobs: WalyJobs) -> [Self] {
        let queued = Set(jobs.waiting.map(\.session))
        let active = jobs.running.filter { $0.tool != "done" && !queued.contains($0.session) }.map { job in
            let progress = job.progress.split(separator: "\n").first.map(String.init) ?? ""
            return Self(id: job.session, title: job.title,
                        status: progress.isEmpty || progress == job.title ? "Working" : progress,
                        tool: job.tool, waiting: false)
        }
        return active + jobs.waiting.map {
            Self(id: $0.session, title: $0.title, status: "Queued", tool: $0.tool, waiting: true)
        }
    }
}

enum WalyCapsuleLayout: Equatable {
    case idle, listening, chat, working, list

    init(state: WalyState, chat: Bool, list: Bool, hasItems: Bool) {
        if state.isListening { self = .listening }
        else if chat { self = .chat }
        else if hasItems { self = list ? .list : .working }
        else if state == .thinking || state == .working { self = .working }
        else { self = .idle }
    }

    var busy: Bool { self == .working || self == .list }

    static let chatHeight: CGFloat = 202
    static func rowsHeight(_ count: Int) -> CGFloat { CGFloat(min(5, count)) * 35 }

    func depth(itemCount: Int) -> CGFloat {
        switch self {
        case .idle, .listening: 0
        case .chat: Self.chatHeight
        case .working: 44
        case .list: 44 + Self.rowsHeight(itemCount) + 18
        }
    }

    static let header: CGFloat = 74
    static var transcriptFont: NSFont { .systemFont(ofSize: 18, weight: .semibold) }

    struct Transcript: Equatable {
        let width: CGFloat
        let fadesLeadingEdge: Bool

        init(_ text: String, available: CGFloat) {
            let measured = ceil((text as NSString).size(withAttributes: [.font: transcriptFont]).width)
            // Bloom, buttons, insets, gaps and the trailing caret.
            let desired = measured + 208
            width = min(available, 640, max(304, desired))
            fadesLeadingEdge = desired > width
        }
    }

    func width(transcript: Transcript, available: CGFloat) -> CGFloat {
        switch self {
        case .listening: transcript.width
        case .idle: min(available, 260)
        case .working: min(available, 254)
        case .list, .chat: min(available, 416)
        }
    }
}
