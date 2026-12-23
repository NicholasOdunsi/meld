import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Waly's interactive workspace bubble. Only the bubble receives pointer input.
struct WalyActionLayer: View {
    let model: WorkspaceModel
    let frame: FrameModel
    let waly: WalyController
    let bounds: CGSize
    let placement: WalyPlacement
    @State private var submittingApproval: String?

    private let bubbleWidth: CGFloat = 320

    private var setupStar: StreamStar? {
        guard model.setupRoomID == frame.visibleStream?.roomID else { return nil }
        return frame.visibleStream?.stars.first { $0.id == model.setupStarID }
    }

    private var editStar: StreamStar? { model.websiteBuild?.star(in: frame.visibleStream) }

    var expression: Bloom.Expression {
        if model.approvalError != nil { return .error }
        if case .failed = model.developmentSetup { return .error }
        if model.walyQuestion != nil { return .asking }
        if model.walyDocUndo != nil || isExplained { return .done }
        if let editStar {
            if editStar.build?.approval != nil { return .asking }
            switch editStar.status {
            case .working: return .working
            case .needs_you: return .asking
            case .done: return .done
            case .stuck: return .error
            }
        }
        return waly.state.isVisible ? waly.expression : .asking
    }

    var pausesFace: Bool {
        expression == .asking && waly.state == .resting && model.walyQuestion == nil
    }

    var body: some View {
        let origin = placement.origin
        ZStack(alignment: .topLeading) {
            WalyFigure(expression: expression, paused: pausesFace || expression == .idle)
                .offset(x: origin.x, y: origin.y)
            WalyBubbleLayout(placement: placement, workspace: bounds) {
                actions
            }
        }
        // Website edits: answer steps that only touch the Build's own copy, or everything after "Approve all".
        // (Setup approvals are answered by WalyDevelopment's wait loop.)
        .task(id: editStar?.build?.approval?.id) { autoApproveEdit() }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.sm) {
            HStack(alignment: .top, spacing: OrionSpacing.sm) {
                VStack(alignment: .leading, spacing: OrionSpacing.xxs) {
                    linkButton
                    Text(message)
                        .lineLimit(isExplained ? 16 : 9)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button {
                    waly.cancel()
                    model.dismissWalyActions()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss Waly")
            }
            if let error = model.approvalError {
                Text(error).font(.caption)
            }
            controls
        }
        .font(OrionFont.ui(size: 13))
        .foregroundStyle(OrionColor.black.color)
        .padding(OrionSpacing.sm)
        .frame(width: bubbleWidth, alignment: .leading)
        .walySpeechBackground()
    }

    /// The pasted link itself opens the page in Browser.
    @ViewBuilder private var linkButton: some View {
        if let link = model.stagedLink {
            Button {
                if model.viewStagedLink() { waly.cancel() }
                else { model.approvalError = "Close a pane to make room for Browser." }
            } label: {
                Text(link.absoluteString)
                    .font(.caption)
                    .underline()
                    .foregroundStyle(OrionColor.electricBlue.color)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .onHover { inside in if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
            .accessibilityLabel(model.githubRepository == nil ? "Open link in Browser" : "Open on GitHub")
        }
    }

    private var message: String {
        if let question = model.walyQuestion {
            // A refused element edit keeps the reason in the bubble, then asks this question.
            if question.message == WalyElementEditor.askOrion,
               let reply = waly.reply, reply.style == .bubble, !reply.text.isEmpty {
                return "\(reply.text)\n\n\(question.message)"
            }
            return question.message
        }
        if let undo = model.walyDocUndo {
            let title = undo.applied.doc.title
            return title.isEmpty ? "Updated your doc." : "Updated “\(title)”."
        }
        switch model.developmentSetup {
        case .siteNotRunning: return "Your site isn’t running yet."
        case .ready: return "What do you want me to do with this repo?"
        case .linking: return "Linking the GitHub repo…"
        case .preparing(let step): return step ?? "Preparing the site…"
        case .awaitingBuild:
            return setupStar?.build?.approval.map { WalyApproval.read($0.summary).sentence } ?? setupStar?.build?.reply
                ?? "The Build needs attention. I’ll show its next action here."
        case .explained(let text): return text
        case .starting: return "Starting the local dev server…"
        case .loading: return "Loading the site in Browser…"
        case .failed(let text): return text
        case nil:
            if let editStar {
                return editStar.build?.approval.map { WalyApproval.read($0.summary).sentence }
                    ?? WalyExplanation.text(from: editStar.build?.reply) ?? editStar.build?.step
                    ?? "Working on the website…"
            }
            if model.websiteBuild != nil { return "Waiting for the website Build to start…" }
            return "What do you want me to do with this link?"
        }
    }

    @ViewBuilder private var controls: some View {
        if let question = model.walyQuestion {
            VStack(alignment: .leading, spacing: OrionSpacing.xs) {
                Button(question.button) {
                    model.walyQuestion = nil
                    waly.clearPrompt()
                    waly.noteAnswer(question.button)
                    waly.beginSetup(question.accept)
                }
                .buttonStyle(.borderedProminent)
                Button(question.decline) {
                    model.walyQuestion = nil
                    waly.clearPrompt()
                    waly.noteAnswer(question.decline)
                    waly.beginSetup(question.answer)
                }
                .buttonStyle(.bordered)
                ForEach(question.others, id: \.title) { other in
                    Button(other.title) {
                        model.walyQuestion = nil
                        waly.clearPrompt()
                        waly.noteAnswer(other.title)
                        waly.beginSetup(other.choose)
                    }
                    .buttonStyle(.bordered)
                }
            }
        } else if model.walyDocUndo != nil {
            Button("Undo") {
                model.docs.afterFlush { WalyDocuments.undo(model: model, waly: waly) }
            }.buttonStyle(.bordered)
        } else if let star = setupStar ?? editStar, let approval = star.build?.approval {
            if model.sentApprovalID == approval.id {
                Text("Waiting for the connected Mac…").font(.caption)
            } else {
                HStack(spacing: OrionSpacing.xs) {
                    Button("Approve") { answer(approval, star: star, approve: true) }
                        .buttonStyle(.borderedProminent)
                    if !WalyApproval.read(approval.summary).isRisky {
                        // One choice instead of a click per step. Risky steps still ask.
                        Button("Approve all") {
                            model.approveAllStarID = star.id
                            answer(approval, star: star, approve: true)
                        }
                        .buttonStyle(.bordered)
                        .help(star.id == model.setupStarID ? "Approve the rest of this setup. Risky steps still ask."
                              : "Approve the rest of this change. Risky steps still ask.")
                    }
                    Button("Decline") { answer(approval, star: star, approve: false) }
                        .buttonStyle(.bordered)
                }
                .disabled(submittingApproval != nil || star.build?.offline == true)
            }
        } else if model.developmentSetup?.isRunning == true || editStar?.status == .working
                    || (model.websiteBuild != nil && editStar == nil) {
            ProgressView().controlSize(.small)
        } else {
            VStack(alignment: .leading, spacing: OrionSpacing.xs) {
                HStack(spacing: OrionSpacing.xs) {
                    if model.developmentSetup != nil {
                        switch model.developmentSetup {
                        case .ready, .explained:
                            Button(setupButtonTitle, action: waly.startDevelopment).buttonStyle(.borderedProminent)
                        case .siteNotRunning:
                            Button("Run the site") { waly.resumeSetup(.canvas) }.buttonStyle(.borderedProminent)
                        default:
                            Button(setupButtonTitle) { waly.resumeSetup(model.setupPurpose) }.buttonStyle(.borderedProminent)
                        }
                    }
                    if case .ready = model.developmentSetup {
                        Button("Explain the code", action: waly.explainRepository).buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private var isExplained: Bool {
        if case .explained = model.developmentSetup { return true }
        return false
    }

    private var setupButtonTitle: String {
        switch model.developmentSetup {
        case .ready, .explained: "Run the site"
        case .awaitingBuild: "Check status"
        default: "Try again"
        }
    }

    private func autoApproveEdit() {
        guard let star = editStar, star.id != model.setupStarID, let approval = star.build?.approval,
              model.sentApprovalID != approval.id else { return }
        let reading = WalyApproval.read(approval.summary)
        guard reading.isSafeToAutoApprove || (model.approveAllStarID == star.id && !reading.isRisky) else { return }
        answer(approval, star: star, approve: true)
    }

    private func answer(_ approval: StreamBuild.Approval, star: StreamStar, approve: Bool) {
        guard submittingApproval == nil, let room = frame.visibleStream?.roomID else { return }
        let isSetup = model.setupStarID == star.id && model.setupRoomID == room
        submittingApproval = approval.id
        model.approvalError = nil
        Task {
            defer { submittingApproval = nil }
            let success = await frame.answerBuildApproval(starID: star.id, requestID: approval.id, approve: approve)
            let message = success ? nil : frame.errorMessage
            if !success { frame.errorMessage = nil }
            guard frame.visibleStream?.roomID == room,
                  (isSetup ? model.setupStarID == star.id : editStar?.id == star.id) else { return }
            guard success else {
                model.approvalError = message ?? "Couldn’t send your decision. Try again."
                return
            }
            model.sentApprovalID = approval.id
            if isSetup {
                if approve { waly.resumeSetup(model.setupPurpose) }
                else {
                    model.setupStarID = nil
                    model.developmentSetup = .failed("Approval declined.")
                }
            }
        }
    }
}
