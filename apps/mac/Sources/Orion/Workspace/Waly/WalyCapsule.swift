import OrionAppCore
import OrionDesignSystem
import SwiftUI

struct WalyCapsule: View {
    let controller: WalyController
    /// The most room the capsule may take: Orion's content area less the margins.
    let room: CGSize
    /// Sets the size of the window around the capsule.
    let resize: @MainActor (CGSize) -> Void
    /// Called on every frame of a size change.
    var moved: @MainActor () -> Void = {}
    /// True while the capsule's window has the keyboard.
    var keyboard = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var zoom
    @State private var spoken = ""
    @FocusState private var editing: Bool
    @State private var selection: TextSelection?
    /// Natural heights, measured at the width the capsule is going to.
    @State private var bodyHeight: CGFloat = 0
    @State private var historyHeight: CGFloat = 0
    @State private var composerHeight: CGFloat = 0
    @State private var replyTextHeight: CGFloat = 0
    @State private var replyScroll = ScrollPosition()
    @State private var questionHeight: CGFloat = 0
    /// The chat's question with its answers.
    @State private var askedHeight: CGFloat = 0
    /// The size on screen. It glides to the target once the window has room for it.
    @State private var shown: CGSize?
    /// The size last asked of the window.
    @State private var held = CGSize.zero
    @State private var turn = 0

    private let accent = OrionColor.dayBreakBlue.color
    private let dim = Color.white.opacity(0.13)
    private let quiet = Color.white.opacity(0.65)
    /// One side margin for the header, the messages, the answers and the text field.
    private let inset = WalyCapsuleLayout.inset
    /// The space between a box's edge and the text in it.
    private let pad = WalyCapsuleLayout.boxPadding

    private struct Fit: Equatable {
        let target: CGSize
        let room: CGSize
    }

    private var partial: String {
        guard controller.state.isListening, controller.state != .summoned else { return "" }
        return controller.listener.transcript.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// What Waly is waiting to have answered, if anything.
    private var question: String? {
        if let prompt = controller.prompt { return prompt.message }
        guard let reply = controller.reply, reply.style == .bubble, !controller.resultIsShowing else { return nil }
        let waiting = controller.state == .needsYou && controller.expression != .error
        return waiting || reply.text.hasSuffix("?") ? reply.text : nil
    }

    var body: some View {
        let items = WalyWorkItem.items(controller.jobs)
        let mode = WalyCapsuleLayout(state: controller.state, chat: controller.chatOpen,
                                     list: controller.listOpen, hasItems: !items.isEmpty)
        let words = controller.finishing ? "Finishing…"
            : spoken.isEmpty ? (controller.state == .summoned ? "Preparing…" : "Listening…") : spoken
        let transcript = WalyCapsuleLayout.Transcript(words, available: room.width)
        let talking = controller.reply != nil || controller.prompt != nil
        let width = talking && mode != .chat && mode != .listening
            ? min(room.width, max(mode.width(transcript: transcript, available: room.width), 360))
            : mode.width(transcript: transcript, available: room.width)
        let most = max(0, room.height - WalyCapsuleLayout.header)
        let below = min(bodyHeight, most)
        let target = CGSize(width: width, height: WalyCapsuleLayout.header + below)
        let size = shown ?? target
        let shape = RoundedRectangle(cornerRadius: size.height <= WalyCapsuleLayout.header ? 29 : 25, style: .continuous)
        VStack(spacing: 0) {
            header(mode, words: words, fade: transcript.fadesLeadingEdge)
                .frame(height: WalyCapsuleLayout.header)
            // It only scrolls when Orion's window is too short for what is below the header.
            ScrollView {
                content(mode, items: items, width: width)
                    .frame(width: width)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bodyHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.never)
            .frame(width: width, height: below)
            .modifier(EdgeFade())
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .font(WalyCapsuleLayout.bodyFont)
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .tint(accent)
        .background(OrionColor.black.color)
        .clipShape(shape)
        .overlay(shape.strokeBorder(dim))
        .modifier(EveryFrame(size: size, action: moved))
        .preferredColorScheme(.dark)
        .onChange(of: Fit(target: target, room: room), initial: true) { old, new in
            // A new line of words, spoken or typing in, is quicker than opening or closing.
            let line = new.target.height - old.target.height
            let words = mode == .listening || (old.target.width == new.target.width && line > 0 && line < 24)
            glide(to: new.target, duration: words ? 0.29 : 0.46, instant: old.room != new.room)
        }
        .onChange(of: mode) {
            if mode != .chat { editing = false }
            if mode != .list { controller.listOpen = false }
        }
        // The field cannot take focus until there is room under the header for it.
        // Focusing it must not take the keyboard: only opening or clicking the chat does that.
        .onChange(of: mode == .chat && below > 0) { _, ready in
            if ready { Task { await focusComposer() } }
        }
        .onChange(of: keyboard) { _, hasKeyboard in
            if hasKeyboard, mode == .chat, below > 0 { Task { await focusComposer() } }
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

    /// The cursor goes after the draft. Focus alone selects it all, and the next key would erase it.
    /// This does not take the keyboard: only the panel does that, when the user opens or clicks the chat.
    private func focusComposer() async {
        guard keyboard else { return }
        editing = true
        await Task.yield()
        selection = TextSelection(insertionPoint: controller.draft.endIndex)
    }

    /// Grow the window first, glide inside it pinned to the top, and only then shrink the window.
    private func glide(to next: CGSize, duration: Double, instant: Bool) {
        turn += 1
        let current = turn
        let jump = instant || still || shown == nil
        Task { @MainActor in
            guard current == turn else { return }
            if jump {
                shown = next
                held = next
                resize(next)
                return
            }
            held = CGSize(width: max(held.width, next.width), height: max(held.height, next.height))
            resize(held)
            withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: duration), completionCriteria: .removed) {
                shown = next
            } completion: {
                guard current == turn else { return }
                held = next
                resize(next)
            }
        }
    }

    private func header(_ mode: WalyCapsuleLayout, words: String, fade: Bool) -> some View {
        let listening = mode == .listening
        let stop = listening || mode.busy
        let expand = mode != .chat
        let face: Bloom.Expression = mode.busy && controller.state == .resting ? .working : controller.expression
        // Working: the three buttons are centred, and in the narrow capsule they reach both margins.
        return HStack(spacing: mode.busy ? 32 : 8) {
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
                    Text("Waly").font(WalyCapsuleLayout.titleFont)
                        .frame(maxWidth: .infinity, alignment: .leading)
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
        .padding(.horizontal, inset)
    }

    private func voiceButton(_ mode: WalyCapsuleLayout) -> some View {
        let stop = mode.busy || mode == .listening
        return roundButton(stop ? "stop.fill" : "mic", mode.busy ? "Stop all tasks" : (stop ? "Stop listening" : "Start listening"),
                           highlighted: !stop && mode != .chat) {
            if mode.busy { controller.stopAllWork() }
            else if stop { Task { await controller.keepListeningAsDraft() } }
            else { controller.tap() }
        }
        .disabled(controller.finishing && !mode.busy)
    }

    private func roundButton(_ symbol: String, _ title: String, highlighted: Bool = false,
                             size: CGFloat = 36, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RoundFace(symbol: symbol, highlighted: highlighted, size: size)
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

    /// Everything under the header. All of its text starts at the same left edge.
    private func content(_ mode: WalyCapsuleLayout, items: [WalyWorkItem], width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if mode == .chat {
                chat(width: width).modifier(Reveal(still: still))
            } else {
                if mode.busy {
                    summary(items, expanded: mode == .list)
                    if mode == .list {
                        workList(items).modifier(Reveal(still: still))
                    }
                }
                if controller.prompt != nil
                    || WalyCapsuleLayout.showsReply(mode: mode, chatOpen: controller.chatOpen, hasReply: controller.reply != nil) {
                    if let question {
                        compactQuestion(question, listening: mode == .listening)
                    } else if let reply = controller.reply {
                        replyView(reply)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func replyView(_ reply: WalyReply) -> some View {
        Button {
            if controller.resultIsShowing { controller.openResult() }
            else { Task { await controller.expandChat() } }
        } label: {
            // The box grows with the words as they type in, then scrolls along with them.
            ScrollView {
                WalyBubble(text: reply.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 17, alignment: .topLeading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { replyTextHeight = $0 }
            }
            .scrollPosition($replyScroll)
            // Reduce Motion shows the whole reply at once, so it stays at the start.
            .onChange(of: replyTextHeight) { if !still { replyScroll.scrollTo(edge: .bottom) } }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.never)
            .frame(height: min(max(17, replyTextHeight), WalyCapsuleLayout.replyHeight))
            .modifier(EdgeFade())
            .contentShape(.rect)
        }
        .onHover { controller.setResultHover($0) }
        .onDisappear { controller.setResultHover(false) }
        .padding(.horizontal, inset).padding(.top, 4).padding(.bottom, inset)
    }

    /// The question, its answers, and where to type a different one.
    private func compactQuestion(_ text: String, listening: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // A reason Waly gave just before asking stays above the question.
            if let reply = controller.reply, controller.prompt != nil, reply.text != text {
                Text(reply.text).foregroundStyle(quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            questionGroup(text)
            if !listening {
                Button { Task { await controller.expandChat() } } label: {
                    Text("Type an answer, or tap ⌥")
                        .foregroundStyle(quiet)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, pad)
                        .frame(height: 41)
                        .modifier(FieldBox(border: dim))
                        .contentShape(.capsule)
                }
                .focusable()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, inset).padding(.top, 4).padding(.bottom, inset)
    }

    /// What Waly asks, with the ways to answer it listed directly underneath. In the chat they share
    /// one bubble and the conversation scrolls. The small capsule has no box, and a very long
    /// question scrolls there, so the answers stay in view.
    private func questionGroup(_ text: String, chatWidth: CGFloat? = nil) -> some View {
        // With answers under it, the question's bubble is as wide as a bubble gets.
        let column: CGFloat? = chatWidth != nil && controller.prompt == nil ? nil : .infinity
        let asked = Text(text).font(WalyCapsuleLayout.questionFont)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: column, alignment: .leading)
        let group = VStack(alignment: .leading, spacing: 8) {
            if chatWidth != nil {
                asked
            } else {
                ScrollView {
                    asked.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { questionHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.never)
                .frame(height: min(questionHeight, WalyCapsuleLayout.replyHeight))
                .modifier(EdgeFade())
            }
            if let prompt = controller.prompt {
                VStack(spacing: 2) {
                    ForEach(Array(prompt.answers.enumerated()), id: \.offset) { index, answer in
                        WalyAnswerButton(letter: WalyCapsuleLayout.answerLetter(index), answer: answer)
                    }
                }
                // The letters line up with the question; only the highlight reaches past them.
                .padding(.horizontal, -WalyCapsuleLayout.answerPadding)
            }
        }
        return Group {
            if let chatWidth {
                group.modifier(MessageBubble(fill: dim))
                    .frame(maxWidth: WalyCapsuleLayout.bubbleWidth(in: chatWidth), alignment: .leading)
            } else {
                group
            }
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
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
                if !items.isEmpty {
                    Image(systemName: "chevron.down").font(.caption.bold()).rotationEffect(.degrees(expanded ? 180 : 0))
                }
            }
            .font(WalyCapsuleLayout.strongFont)
            .padding(.horizontal, inset)
            .frame(height: WalyCapsuleLayout.summaryHeight).contentShape(.rect)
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
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(item.waiting ? Color.white.opacity(0.45) : accent)
                            .frame(width: WalyDots.width)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(WalyCapsuleLayout.strongFont)
                            Text(item.status).font(WalyCapsuleLayout.captionFont)
                                .foregroundStyle(item.waiting ? Color.white.opacity(0.45) : quiet)
                        }
                        Spacer(minLength: 0)
                    }
                    .lineLimit(1).frame(height: WalyCapsuleLayout.rowHeight)
                    .overlay(alignment: .top) {
                        if index > 0 { Rectangle().fill(dim).frame(height: 1).padding(.leading, WalyDots.width + 8) }
                    }
                    .help("\(item.title) — \(item.status)")
                    .focusable()
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(item.title), \(item.status)")
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.never)
        .frame(height: WalyCapsuleLayout.rowsHeight(items.count))
        .modifier(EdgeFade())
        .padding(.horizontal, inset).padding(.bottom, 10)
    }

    private func chat(width: CGFloat) -> some View {
        let asked = question
        var lines = controller.messages
        // The open question is drawn with its answers, so it is not also a line above them.
        if let asked, let index = lines.lastIndex(where: { !$0.fromUser && $0.text == asked }) {
            lines.remove(at: index)
        }
        // The composer stays put; the conversation takes what is left and scrolls.
        let most = max(0, min(WalyCapsuleLayout.historyHeight,
                              room.height - WalyCapsuleLayout.header - composerHeight - 4 - 14 - inset))
        // Turns stand apart. Lines of one turn stay close.
        let turn: CGFloat = 18
        let within: CGFloat = 6
        // The space over the question. With too little room to show anything of the line above it,
        // that line is pushed fully out of sight instead of leaving a sliver.
        // Its answers sit close under it, so it stands a little further from the line above.
        let usual = lines.last.map { $0.fromUser ? turn : 2 * within } ?? 0
        let spare = most - askedHeight
        let squeezed = asked != nil && !lines.isEmpty && askedHeight > 0 && spare >= 0 && spare < usual + 36
        let lead = squeezed ? max(usual, spare) : usual
        return VStack(alignment: .leading, spacing: 14) {
            if !lines.isEmpty || asked != nil {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                            message(line, width: width)
                                .padding(.top, index == 0 ? 0 : lines[index - 1].fromUser == line.fromUser ? within : turn)
                        }
                        if let asked {
                            questionGroup(asked, chatWidth: width)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { askedHeight = $0 }
                                .padding(.top, lead)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { historyHeight = $0 }
                }
                .defaultScrollAnchor(.bottom)
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.never)
                .frame(height: min(historyHeight, most))
                // When squeezed the fade stops short of the question.
                .modifier(EdgeFade(top: squeezed ? min(24, max(0, spare)) : 24))
            }
            composer(asked: asked != nil)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
        }
        .padding(.horizontal, inset).padding(.top, 4).padding(.bottom, inset)
    }

    /// Both speak in bubbles that hug their words: the owner's on the right, Waly's on the left.
    private func message(_ line: WalyController.Message, width: CGFloat) -> some View {
        let side: Alignment = line.fromUser ? .trailing : .leading
        return Text(line.text)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .modifier(MessageBubble(fill: line.fromUser ? accent.opacity(WalyCapsuleLayout.ownBubbleOpacity) : dim))
            .frame(maxWidth: WalyCapsuleLayout.bubbleWidth(in: width), alignment: side)
            .frame(maxWidth: .infinity, alignment: side)
    }

    private func composer(asked: Bool) -> some View {
        @Bindable var waly = controller
        return HStack(alignment: .bottom, spacing: 8) {
            TextField("", text: $waly.draft, selection: $selection,
                      prompt: Text(asked ? "Type your answer" : "Message Waly").foregroundStyle(quiet), axis: .vertical)
                .textFieldStyle(.plain)
                .foregroundStyle(.white)
                .lineLimit(1...4)
                .padding(.vertical, 6)
                .focused($editing)
                .modifier(DraftAnchor(enabled: !still, space: zoom))
                .task { await focusComposer() }
            roundButton("arrow.up", "Send", highlighted: true, size: 29) { controller.sendDraft() }
                .disabled(controller.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.leading, pad).padding(.trailing, 6).padding(.vertical, 6)
        // The accent means typing lands here, so not while another window has the keyboard.
        .modifier(FieldBox(border: editing && keyboard ? accent : dim))
    }
}

/// The box around something said. Increase Contrast gives it an outline.
private struct MessageBubble: ViewModifier {
    let fill: Color
    @Environment(\.colorSchemeContrast) private var contrast
    private let shape = RoundedRectangle(cornerRadius: 16, style: .circular)

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, WalyCapsuleLayout.boxPadding).padding(.vertical, 8)
            .background(fill, in: shape)
            .overlay { if contrast == .increased { shape.strokeBorder(.white.opacity(0.6)) } }
    }
}

private struct RoundFace: View {
    let symbol: String
    let highlighted: Bool
    let size: CGFloat
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        // Only a button that can be pressed carries the accent.
        let lit = highlighted && enabled
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(lit ? Color.black : .white.opacity(enabled ? 1 : 0.4))
            .frame(width: size, height: size)
            .background(lit ? OrionColor.dayBreakBlue.color : Color.white.opacity(0.13), in: Circle())
            .contentShape(.circle)
    }
}

/// One of the answers to a question. They look alike: Waly recommends none of them.
struct WalyAnswerButton: View {
    let letter: String
    let answer: WalyController.WalyAnswer
    @State private var hovered = false
    @FocusState private var focused: Bool

    var body: some View {
        Button(answer.title, action: answer.choose)
            .buttonStyle(Style(letter: letter, hovered: hovered, focused: focused))
            .onHover { hovered = $0 }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.return, .space]) { _ in
                answer.choose()
                return .handled
            }
    }

    private struct Style: ButtonStyle {
        let letter: String
        let hovered: Bool
        let focused: Bool

        func makeBody(configuration: Configuration) -> some View {
            WalyAnswerFace(letter: letter, label: configuration.label, hovered: hovered,
                           pressed: configuration.isPressed, focused: focused)
        }
    }
}

/// A lettered row. It has no box of its own until it is pointed at, pressed or focused.
struct WalyAnswerFace<Label: View>: View {
    let letter: String
    let label: Label
    var hovered = false
    var pressed = false
    var focused = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .circular)
        let outline: Color = focused ? OrionColor.dayBreakBlue.color : .white.opacity(contrast == .increased ? 0.6 : 0)
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(letter).foregroundStyle(.white.opacity(0.65))
                .frame(width: 12, alignment: .leading)
            label
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(WalyCapsuleLayout.strongFont)
        .foregroundStyle(.white)
        .padding(.horizontal, WalyCapsuleLayout.answerPadding).padding(.vertical, 6)
        .background(Color.white.opacity(pressed ? 0.2 : hovered ? 0.12 : 0), in: shape)
        .overlay(shape.strokeBorder(outline, lineWidth: focused ? 2 : 1))
        .contentShape(shape)
        .scaleEffect(pressed ? 0.98 : 1)
    }
}

/// Fades an edge of a scroll view only while there is more to scroll to past it,
/// instead of cutting a line in half.
private struct EdgeFade: ViewModifier {
    var top: CGFloat = 24
    @State private var more = More()

    private struct More: Equatable {
        var above = false
        var below = false
    }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: More.self) { scroll in
                let passed = scroll.contentOffset.y + scroll.contentInsets.top
                return More(above: passed > 1, below: scroll.contentSize.height - scroll.containerSize.height - passed > 1)
            } action: { _, new in more = new }
            .mask {
                VStack(spacing: 0) {
                    if more.above { LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: .bottom).frame(height: top) }
                    Color.white
                    if more.below { LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .bottom).frame(height: 24) }
                }
            }
    }
}

/// The composer's box, also used where a question points to it.
private struct FieldBox: ViewModifier {
    let border: Color
    private let shape = RoundedRectangle(cornerRadius: 20, style: .circular)

    func body(content: Content) -> some View {
        content
            .background(.white.opacity(0.1), in: shape)
            .overlay(shape.strokeBorder(border))
    }
}

/// The design's entrance for the chat and the list: they drop in just after the capsule starts to open.
private struct Reveal: ViewModifier {
    let still: Bool
    @State private var arrived = false

    func body(content: Content) -> some View {
        content
            .opacity(still || arrived ? 1 : 0)
            .offset(y: still || arrived ? 0 : -11)
            .onAppear { withAnimation(.easeOut(duration: 0.32).delay(0.13)) { arrived = true } }
    }
}

/// AppKit caches a window's shadow, so it is redrawn on each frame of a glide.
private struct EveryFrame: ViewModifier, Animatable {
    var size: CGSize
    let action: @MainActor () -> Void

    nonisolated var animatableData: CGSize.AnimatableData {
        get { MainActor.assumeIsolated { size.animatableData } }
        set { MainActor.assumeIsolated { size.animatableData = newValue; action() } }
    }

    func body(content: Content) -> some View { content }
}

/// Three dots, bouncing while work is actually running. Reduce Motion holds them still.
private struct WalyDots: View {
    /// Also the width of the icons in the task list, so every label starts at one edge.
    static let width: CGFloat = 21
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
            .frame(width: Self.width, height: 14)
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
