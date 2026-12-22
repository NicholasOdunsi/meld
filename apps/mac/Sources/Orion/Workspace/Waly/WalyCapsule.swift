import OrionAppCore
import OrionDesignSystem
import SwiftUI

struct WalyCapsule: View {
    let controller: WalyController
    let available: CGFloat
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var zoom
    @State private var spoken = ""
    @FocusState private var editing: Bool
    @State private var selection: TextSelection?

    private let accent = OrionColor.dayBreakBlue.color
    private let dim = Color.white.opacity(0.13)

    private var partial: String {
        guard controller.state.isListening, controller.state != .summoned else { return "" }
        return controller.listener.transcript.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    var body: some View {
        let items = WalyWorkItem.items(controller.jobs)
        let mode = WalyCapsuleLayout(state: controller.state, chat: controller.chatOpen,
                                     list: controller.listOpen, hasItems: !items.isEmpty)
        let words = controller.finishing ? "Finishing…"
            : spoken.isEmpty ? (controller.state == .summoned ? "Preparing…" : "Listening…") : spoken
        let transcript = WalyCapsuleLayout.Transcript(words, available: available)
        let width = controller.reply != nil && mode != .chat && mode != .listening
            ? min(available, max(mode.width(transcript: transcript, available: available), 360))
            : mode.width(transcript: transcript, available: available)
        let shape = RoundedRectangle(cornerRadius: mode == .idle || mode == .listening ? 29 : 25, style: .continuous)
        VStack(spacing: 0) {
            header(mode, words: words, fade: transcript.fadesLeadingEdge)
                .frame(height: WalyCapsuleLayout.header)
            VStack(spacing: 0) {
                if mode == .chat {
                    chat.transition(reveal)
                } else if mode.busy {
                    summary(items, expanded: mode == .list)
                    if mode == .list {
                        workList(items).transition(reveal)
                    }
                }
            }
            .frame(height: mode.depth(itemCount: items.count) + (mode == .chat && controller.prompt != nil ? 36 : 0), alignment: .top)
            if WalyCapsuleLayout.showsReply(mode: mode, chatOpen: controller.chatOpen, hasReply: controller.reply != nil),
               let reply = controller.reply {
                Button {
                    if controller.resultIsShowing { controller.openResult() }
                    else { Task { await controller.expandChat() } }
                } label: {
                    ScrollView {
                        WalyBubble(text: reply.text).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 20).padding(.bottom, 14)
                    }
                    .frame(maxHeight: WalyCapsuleLayout.replyHeight)
                }
                .onHover { controller.setResultHover($0) }
                .onDisappear { controller.setResultHover(false) }
            }
        }
        .frame(width: width)
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .tint(accent)
        .background(OrionColor.black.color)
        .clipShape(shape)
        .overlay(shape.strokeBorder(dim))
        .preferredColorScheme(.dark)
        // The panel grows at once. Animating width or mode inside that window drops the capsule, then lifts it.
        .animation(nil, value: width)
        .animation(nil, value: mode)
        .onChange(of: mode) {
            editing = mode == .chat
            if mode != .list { controller.listOpen = false }
        }
        .task(id: partial) {
            let text = partial
            // Recognition can revise a suffix or deliver several words in a single partial.
            guard !still, text.hasPrefix(spoken), !text.isEmpty else { spoken = text; return }
            let additions = text.dropFirst(spoken.count).split(separator: " ")
            for word in additions {
                guard !Task.isCancelled else { return }
                spoken = String(text[..<word.endIndex])
                if additions.count > 1 { try? await Task.sleep(for: .milliseconds(70)) }
            }
        }
    }

    private var reveal: AnyTransition {
        still ? .identity : .offset(y: -11).combined(with: .opacity)
            .animation(.easeOut(duration: 0.32).delay(0.13))
    }

    private func header(_ mode: WalyCapsuleLayout, words: String, fade: Bool) -> some View {
        let listening = mode == .listening
        let stop = listening || mode.busy
        let expand = mode != .chat
        let face: Bloom.Expression = mode.busy && controller.state == .resting ? .working : controller.expression
        return HStack(spacing: mode.busy ? 20 : 8) {
            if mode.busy { voiceButton(mode) }
            Button {
                if stop { Task { await controller.expandChat() } } else { controller.tap() }
            } label: {
                Bloom(expression: face, paused: WalyCapsuleLayout.pausesBloom(state: controller.state, busy: mode.busy))
                    .frame(width: 44, height: 44)
                    .overlay { if listening { pulse } }
            }
            .focusable()
            .accessibilityLabel("\(face.label). \(stop ? "Expand chat" : "Start listening")")
            if !mode.busy {
                if listening {
                    HStack(spacing: 4) {
                        Text(words).font(Font(WalyCapsuleLayout.transcriptFont))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Capsule().fill(accent).frame(width: 2, height: 15)
                            .accessibilityHidden(true)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: fade ? .trailing : .leading)
                    .mask {
                        HStack(spacing: 0) {
                            if fade { LinearGradient(colors: [.clear, .white], startPoint: .leading, endPoint: .trailing).frame(width: 32) }
                            Color.white
                        }
                    }
                    .clipped()
                    .modifier(DraftAnchor(enabled: !still, space: zoom))
                    .transition(still ? .identity : .asymmetric(insertion: .opacity, removal: .scale(scale: 1.12, anchor: .leading).combined(with: .opacity)))
                    .accessibilityLabel(words)
                } else {
                    Text("Waly").font(.system(size: 15, weight: .semibold))
                    Spacer(minLength: 0)
                }
                voiceButton(mode)
                if listening {
                    roundButton("arrow.up", "Send", highlighted: true) { controller.tap() }
                        .disabled(!controller.finishing && controller.listener.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            roundButton(expand ? "arrow.down.left.and.arrow.up.right" : "arrow.up.right.and.arrow.down.left",
                        expand ? "Expand chat" : "Collapse chat") {
                if expand { Task { await controller.expandChat() } } else { controller.collapse() }
            }
            .focusable()
            .accessibilityLabel(expand ? "Expand chat" : "Collapse chat")
        }
        .padding(.horizontal, 11)
    }

    private func voiceButton(_ mode: WalyCapsuleLayout) -> some View {
        let stop = mode.busy || mode == .listening
        return roundButton(stop ? "stop.fill" : "mic", mode.busy ? "Stop all tasks" : (stop ? "Stop listening" : "Start listening"),
                           highlighted: !stop) {
            if mode.busy { controller.stopAllWork() }
            else if stop { Task { await controller.keepListeningAsDraft() } }
            else { controller.tap() }
        }
        .disabled(controller.finishing && !mode.busy)
    }

    private func roundButton(_ symbol: String, _ title: String, highlighted: Bool = false,
                             size: CGFloat = 36, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(highlighted ? Color.black : .white)
                .frame(width: size, height: size)
                .background(highlighted ? accent : dim, in: Circle())
                .contentShape(.circle)
        }
        .help(title).accessibilityLabel(title)
    }

    private var pulse: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { tick in
            let period = spoken.isEmpty ? 1.4 : 0.62
            let phase = still ? 0 : (1 + sin(tick.date.timeIntervalSinceReferenceDate * 2 * .pi / period)) / 2
            Circle().stroke(accent, lineWidth: 1.5)
                .shadow(color: accent.opacity(still ? 0 : 0.38), radius: still ? 0 : 7)
                .scaleEffect(still ? 1 : 0.9 + phase * 0.16)
                .opacity(still ? 1 : 0.38 + phase * 0.62)
        }
    }

    private func summary(_ items: [WalyWorkItem], expanded: Bool) -> some View {
        let count = items.filter { !$0.waiting }.count
        let title = switch count {
        case 0 where items.isEmpty: controller.state == .thinking ? "Thinking…" : "Working…"
        case 0: "Waiting to start"
        case 1: "1 item working"
        default: "\(count) items working"
        }
        return Button {
            controller.listOpen.toggle()
            if controller.listOpen { controller.requestListFocus() }
        } label: {
            HStack(spacing: 8) {
                WalyDots(moving: count > 0)
                Text(title)
                if !items.isEmpty {
                    Image(systemName: "chevron.down").font(.caption.bold()).rotationEffect(.degrees(expanded ? 180 : 0))
                }
            }
            .frame(maxWidth: .infinity).frame(height: WalyCapsuleLayout.summaryHeight).contentShape(.rect)
        }
        .disabled(items.isEmpty)
        .focusable()
        .accessibilityLabel(title)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .accessibilityHint("Shows or hides the tasks Waly is working on")
        .accessibilityAddTraits(.isButton)
    }

    private func workList(_ items: [WalyWorkItem]) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: 9) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(item.waiting ? Color.white.opacity(0.45) : accent)
                            .frame(width: 16)
                        Text(item.title).layoutPriority(1)
                        Spacer(minLength: 0)
                        Text(item.status).font(.system(size: 12)).foregroundStyle(.white.opacity(item.waiting ? 0.45 : 0.75))
                            .frame(minWidth: 60, maxWidth: 118, alignment: .trailing)
                    }
                    .lineLimit(1).frame(height: 28).font(.system(size: 13, weight: .medium))
                    .overlay(alignment: .top) {
                        if index > 0 { Rectangle().fill(dim).frame(height: 1) }
                    }
                    .help("\(item.title) — \(item.status)")
                    .focusable()
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(item.title), \(item.status)")
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: WalyCapsuleLayout.rowsHeight(items.count))
        .padding(.horizontal, 18).padding(.bottom, 12)
    }

    private var chat: some View {
        @Bindable var waly = controller
        return VStack(spacing: 9) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(waly.messages) { line in
                        Text(line.text)
                            .textSelection(.enabled)
                            .padding(.horizontal, line.fromUser ? 14 : 0)
                            .padding(.vertical, line.fromUser ? 6 : 0)
                            .background(line.fromUser ? dim : .clear, in: .rect(cornerRadius: 19))
                            .frame(maxWidth: .infinity, alignment: line.fromUser ? .trailing : .leading)
                    }
                }
            }
            .defaultScrollAnchor(.bottom)
            if let prompt = waly.prompt {
                HStack(spacing: 8) {
                    Button(prompt.acceptTitle, action: prompt.accept)
                        .buttonStyle(.borderedProminent)
                    Button(prompt.declineTitle, action: prompt.decline)
                        .buttonStyle(.bordered)
                }
            }
            HStack(spacing: 8) {
                TextField("", text: $waly.draft, selection: $selection,
                          prompt: Text("Message Waly").foregroundStyle(.white.opacity(0.65)), axis: .vertical)
                    .textFieldStyle(.plain)
                    .foregroundStyle(.white)
                    .lineLimit(1...4)
                    .focused($editing)
                    .modifier(DraftAnchor(enabled: !still, space: zoom))
                    .task {
                        editing = true
                        await Task.yield()
                        selection = TextSelection(insertionPoint: controller.draft.endIndex)
                    }
                roundButton("arrow.up", "Send", highlighted: true, size: 29) { controller.sendDraft() }
                    .disabled(controller.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 6)
            .background(.white.opacity(0.1), in: .rect(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(editing ? accent : dim))
            .layoutPriority(1)
        }
        .padding(.horizontal, 13).padding(.bottom, 12).padding(.top, 7)
        .frame(height: WalyCapsuleLayout.chatHeight + (controller.prompt == nil ? 0 : 36))
    }
}

/// Three dots, bouncing while work is actually running. Reduce Motion holds them still.
private struct WalyDots: View {
    let moving: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still || !moving)) { tick in
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { index in
                    let shift = Double(index) * 2 * Double.pi / 3
                    let phase = still || !moving ? 0 : (1 + sin(tick.date.timeIntervalSinceReferenceDate * .pi + shift)) / 2
                    Circle().fill(OrionColor.dayBreakBlue.color)
                        .frame(width: 5, height: 5)
                        .offset(y: -phase * 3)
                        .opacity(1 - phase * 0.8)
                }
            }
            .frame(width: 21, height: 14)
        }
        .accessibilityHidden(true)
    }
}

/// Carries the live words into the composer. Reduce Motion swaps them in place.
private struct DraftAnchor: ViewModifier {
    let enabled: Bool
    let space: Namespace.ID

    func body(content: Content) -> some View {
        if enabled {
            content.matchedGeometryEffect(id: "draft", in: space, properties: .position, anchor: .leading)
        } else {
            content
        }
    }
}
