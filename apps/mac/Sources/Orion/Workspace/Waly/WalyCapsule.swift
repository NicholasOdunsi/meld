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
        let words = spoken.isEmpty ? (controller.state == .summoned ? "Preparing…" : "Listening…") : spoken
        let transcript = WalyCapsuleLayout.Transcript(words, available: available)
        let width = mode.width(transcript: transcript, available: available)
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
            .frame(height: mode.depth(itemCount: items.count), alignment: .top)
            if mode != .chat, let reply = controller.reply,
               controller.resultIsShowing || mode == .idle || mode == .listening {
                Button {
                    if controller.resultIsShowing { controller.openResult() }
                    else { controller.expandChat() }
                } label: {
                    WalyBubble(text: reply.text).lineLimit(3).multilineTextAlignment(.center)
                        .padding(.horizontal, 20).padding(.bottom, 14)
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
        .animation(still ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.29), value: width)
        .animation(still ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.46), value: mode)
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
        return HStack(spacing: mode.busy ? 20 : 8) {
            if mode.busy { voiceButton(mode) }
            Button {
                if stop { controller.expandChat() } else { controller.tap() }
            } label: {
                Bloom(expression: mode.busy && controller.state == .resting ? .working : controller.expression)
                    .frame(width: 44, height: 44)
                    .overlay { if listening { pulse } }
            }
            .accessibilityLabel(stop ? "Expand chat" : "Start listening")
            if !mode.busy {
                if listening {
                    HStack(spacing: 4) {
                        Text(words).font(Font(WalyCapsuleLayout.transcriptFont))
                            .fixedSize()
                        Capsule().fill(accent).frame(width: 2, height: 15)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: fade ? .trailing : .leading)
                    .mask {
                        HStack(spacing: 0) {
                            if fade { LinearGradient(colors: [.clear, .white], startPoint: .leading, endPoint: .trailing).frame(width: 26) }
                            Color.white
                        }
                    }
                    .matchedGeometryEffect(id: "draft", in: zoom, properties: .position, anchor: .leading)
                    .transition(.asymmetric(insertion: .opacity, removal: .scale(scale: 1.12, anchor: .leading).combined(with: .opacity)))
                    .accessibilityLabel(words)
                } else {
                    Text("Waly").font(.system(size: 15, weight: .semibold))
                    Spacer(minLength: 0)
                }
                voiceButton(mode)
            }
            roundButton(expand ? "arrow.down.left.and.arrow.up.right" : "arrow.up.right.and.arrow.down.left",
                        expand ? "Expand chat" : "Collapse chat") {
                if expand { controller.expandChat() } else { controller.collapse() }
            }
        }
        .padding(.horizontal, 11)
    }

    private func voiceButton(_ mode: WalyCapsuleLayout) -> some View {
        let stop = mode.busy || mode == .listening
        return roundButton(stop ? "stop.fill" : "mic", mode.busy ? "Stop all tasks" : (stop ? "Stop listening" : "Start listening"),
                           highlighted: !stop) {
            if mode.busy { controller.stopAllWork() }
            else if stop { controller.cancel() }
            else { controller.tap() }
        }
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
            let phase = still ? 1 : (1 + sin(tick.date.timeIntervalSinceReferenceDate * 2 * .pi / period)) / 2
            Circle().stroke(accent, lineWidth: 1.5).shadow(color: accent.opacity(0.38), radius: 7)
                .scaleEffect(0.9 + phase * 0.16).opacity(0.38 + phase * 0.62)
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
        } label: {
            HStack(spacing: 8) {
                WalyActivityGrid(waiting: count == 0 && !items.isEmpty)
                    .frame(width: 14, height: 14)
                Text(title)
                if !items.isEmpty {
                    Image(systemName: "chevron.down").font(.caption.bold()).rotationEffect(.degrees(expanded ? 180 : 0))
                }
            }
            .frame(maxWidth: .infinity).frame(height: WalyCapsuleLayout.summaryHeight).contentShape(.rect)
        }
        .disabled(items.isEmpty)
    }

    private func workList(_ items: [WalyWorkItem]) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    HStack(spacing: 9) {
                        WalyActivityGrid(waiting: item.waiting)
                            .frame(width: 11, height: 11)
                        Text(item.title).layoutPriority(1)
                        Spacer(minLength: 0)
                        Text(item.status).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
                            .frame(minWidth: 60, maxWidth: 118, alignment: .trailing)
                    }
                    .lineLimit(1).frame(height: 28).font(.system(size: 13, weight: .medium))
                    .help("\(item.title) — \(item.status)")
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
            HStack(spacing: 8) {
                TextField("", text: $waly.draft, selection: $selection,
                          prompt: Text("Message Waly").foregroundStyle(.white.opacity(0.65)), axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...4)
                    .focused($editing)
                    .matchedGeometryEffect(id: "draft", in: zoom, properties: .position, anchor: .leading)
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
        }
        .padding(.horizontal, 13).padding(.bottom, 12).padding(.top, 7)
        .frame(height: WalyCapsuleLayout.chatHeight)
    }
}

/// A low-frequency pixel chase. The static pose keeps queued and active work distinct.
private struct WalyActivityGrid: View {
    let waiting: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.12, paused: still || waiting)) { tick in
            let phase = still || waiting ? 0 : Int(tick.date.timeIntervalSinceReferenceDate / 0.12) % 8
            Canvas { context, size in
                let unit = size.width / 7
                let color = waiting ? Color.white.opacity(0.45) : OrionColor.nectarineOrange.color
                // Bright pixels travel clockwise around a dim center.
                let order = [0, 1, 2, 7, 9, 3, 6, 5, 4]
                for (index, step) in order.enumerated() {
                    let age = (phase - step + 8) % 8
                    let opacity = step == 9 ? 0.25 : max(0.22, 1 - Double(age) * 0.16)
                    let x = CGFloat(index % 3) * 2.75 * unit
                    let y = CGFloat(index / 3) * 2.75 * unit
                    let rect = CGRect(x: x, y: y, width: 1.5 * unit, height: 1.5 * unit)
                    context.fill(Path(rect), with: .color(color.opacity(opacity)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
