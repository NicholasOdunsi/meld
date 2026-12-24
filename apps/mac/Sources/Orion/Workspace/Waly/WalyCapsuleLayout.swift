import AppKit
import OrionAppCore
import SwiftUI

struct WalyWorkItem: Identifiable, Equatable {
    let id: Int
    let title: String
    let status: String
    let tool: String
    let waiting: Bool

    /// A small mark for the row. Item threads are not opened from here.
    var symbol: String {
        if tool.contains("doc") { return "doc.text" }
        if tool.contains("screen") || tool == "draw" || tool == "variations" { return "photo" }
        return "list.bullet"
    }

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

/// Esc collapses the chat or the work list. Return sends the draft. Shift-Return stays a newline.
enum WalyCapsuleCommand: Equatable {
    case collapse, send, expand, list
}

enum WalyCapsuleKeys {
    static func command(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, editing: Bool, marked: Bool) -> WalyCapsuleCommand? {
        let extra = modifiers.intersection([.shift, .command, .option, .control])
        // Esc cancels an unfinished Japanese or Chinese composition. It must not close the chat.
        if keyCode == 53, extra.isEmpty, !marked { return .collapse }
        if editing, !marked, extra.isEmpty, keyCode == 36 || keyCode == 76 { return .send }
        // ⌘E expands or collapses the chat. ⌘L opens or closes the task list.
        if extra == .command, keyCode == 14 { return .expand }
        if extra == .command, keyCode == 37 { return .list }
        return nil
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

    /// Errors and prompts stay on the capsule even while other work is running.
    static func showsReply(mode: WalyCapsuleLayout, chatOpen: Bool, hasReply: Bool) -> Bool {
        hasReply && !chatOpen && mode != .chat
    }

    /// Idle Bloom holds still. Work in progress still animates.
    static func pausesBloom(state: WalyState, busy: Bool) -> Bool {
        state == .resting && !busy
    }

    /// The most the conversation takes above the composer before it scrolls.
    static let historyHeight: CGFloat = 300
    static let rowHeight: CGFloat = 40
    /// Five rows. With more, part of the sixth shows, faded, to say the list scrolls.
    static func rowsHeight(_ count: Int) -> CGFloat { CGFloat(min(5, count)) * rowHeight + (count > 5 ? 24 : 0) }

    static let summaryHeight: CGFloat = 34
    static let replyHeight: CGFloat = 120
    static let header: CGFloat = 58
    /// The side margin of everything in the capsule.
    static let inset: CGFloat = 14
    /// The space between a box's edge and the text in it.
    static let boxPadding: CGFloat = 12
    /// The space between an answer's highlight and its letter.
    static let answerPadding: CGFloat = 8
    static func answerLetter(_ index: Int) -> String { String(UnicodeScalar(UInt8(ascii: "A") + UInt8(index % 26))) }
    /// The widest a message bubble gets in a capsule of this width, so that room is left on the other side.
    static func bubbleWidth(in width: CGFloat) -> CGFloat { floor((width - 2 * inset) * 0.83) }
    /// How much of the accent is mixed into the black behind the owner's words. White must stay easy to read.
    static let ownBubbleOpacity = 0.4
    /// The name and the live words are 15, everything else that is read is 14, small labels are 12.
    /// Messages are regular; names of things and answers are medium; Waly's question is semibold.
    static let titleFont = Font.system(size: 15, weight: .semibold)
    static let bodyFont = Font.system(size: 14)
    static let strongFont = Font.system(size: 14, weight: .medium)
    static let questionFont = Font.system(size: 14, weight: .semibold)
    static let captionFont = Font.system(size: 12)
    static var transcriptFont: NSFont { .systemFont(ofSize: 15, weight: .semibold) }

    struct Transcript: Equatable {
        let width: CGFloat
        let fadesLeadingEdge: Bool

        init(_ text: String, available: CGFloat) {
            let measured = ceil((text as NSString).size(withAttributes: [.font: transcriptFont]).width)
            // Bloom, Stop, Send, Expand, insets, gaps and the trailing caret.
            let desired = measured + 218
            width = min(available, 524, max(250, desired))
            fadesLeadingEdge = desired > width
        }
    }

    func width(transcript: Transcript, available: CGFloat) -> CGFloat {
        switch self {
        case .listening: transcript.width
        case .idle: min(available, 210)
        case .working: min(available, 208)
        case .list: min(available, 328)
        case .chat: min(available, 360)
        }
    }
}
