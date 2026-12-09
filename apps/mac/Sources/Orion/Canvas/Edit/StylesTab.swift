import OrionDesignSystem
import SwiftUI

/// The sentences Styles shows when classes cannot be edited as chips.
enum StyleNotice {
    static let notLiteral = "These classes are worked out by code (for example with cn()), so edit them in Code or describe the change."
    static let noTailwind = "This app doesn't use Tailwind."

    static func message(for reason: String?) -> String? {
        switch reason {
        case "not-literal": notLiteral
        case "no-tailwind": noTailwind
        default: nil
        }
    }
}

/// One class chip. Identity stays put while the name list is edited.
struct StyleChip: Identifiable, Equatable {
    let id: UUID
    let name: String

    init(name: String) {
        id = UUID()
        self.name = name
    }
}

/// Holds the class list and sends it once, 400 ms after the last add or remove.
@MainActor
@Observable
final class ClassEditBuffer {
    static let pause: Duration = .milliseconds(400)

    private(set) var classes: [StyleChip]
    private(set) var isWaiting = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var baseline: [String]
    @ObservationIgnored private let delay: Duration
    @ObservationIgnored private let send: @MainActor ([String]) -> Void

    init(classes: [String] = [], pause: Duration = ClassEditBuffer.pause, send: @escaping @MainActor ([String]) -> Void) {
        self.classes = classes.map { StyleChip(name: $0) }
        self.baseline = classes
        self.delay = pause
        self.send = send
    }

    /// Replaces the list from the helper without sending it back.
    func replace(_ names: [String]) {
        generation += 1
        task?.cancel()
        task = nil
        isWaiting = false
        baseline = names
        classes = names.map { StyleChip(name: $0) }
    }

    func remove(at index: Int) {
        guard classes.indices.contains(index) else { return }
        classes.remove(at: index)
        schedule()
    }

    func remove(id: UUID) {
        guard let index = classes.firstIndex(where: { $0.id == id }) else { return }
        remove(at: index)
    }

    /// Return adds. Spaces become several classes. A blank field does nothing.
    func add(_ draft: String) {
        let parts = Self.tokens(in: draft)
        guard !parts.isEmpty else { return }
        classes.append(contentsOf: parts.map { StyleChip(name: $0) })
        schedule()
    }

    static func tokens(in draft: String) -> [String] {
        draft.split(whereSeparator: \.isWhitespace).map(String.init).filter(isClass)
    }

    /// The helper rejects anything outside this shape, so those tokens never join the list.
    static func isClass(_ text: String) -> Bool {
        guard (1...80).contains(text.count) else { return false }
        return text.unicodeScalars.allSatisfy { scalar in
            scalar != "\"" && scalar != "'" && scalar != "`" && scalar != "{" && scalar != "}"
                && scalar != "<" && scalar != ">" && !CharacterSet.whitespacesAndNewlines.contains(scalar)
        }
    }

    private func schedule() {
        generation += 1
        let token = generation
        isWaiting = true
        task?.cancel()
        let delay = self.delay
        task = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, token == generation else { return }
            let names = classes.map(\.name)
            isWaiting = false
            task = nil
            guard names != baseline else { return }
            baseline = names
            send(names)
        }
    }
}

/// The selected element's classes. Chips come off with ×. One field adds more.
struct StylesTab: View {
    let editor: PreviewEditor
    @State private var buffer: ClassEditBuffer
    @State private var draft = ""
    @FocusState private var fieldFocused: Bool

    init(editor: PreviewEditor) {
        self.editor = editor
        _buffer = State(initialValue: ClassEditBuffer { names in
            Task { await editor.handle(.setClasses(names)) }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.sm) {
            if let message = StyleNotice.message(for: editor.classReason) {
                Text(message)
                    .font(OrionFont.ui(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ChipWrap(spacing: OrionSpacing.xxs) {
                    ForEach(buffer.classes) { chip in
                        StyleChipButton(name: chip.name, enabled: editsEnabled) {
                            guard editsEnabled else { return }
                            buffer.remove(id: chip.id)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                StyleClassField(draft: $draft, focused: $fieldFocused, enabled: editsEnabled && editor.hasSource, onSubmit: addDraft)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Styles")
        .task(id: editor.selection?.selectionId ?? "none") { await load() }
    }

    private var editsEnabled: Bool {
        editor.selection?.locked == nil && editor.selection?.pending != true
    }

    private func addDraft() {
        guard editsEnabled else { return }
        buffer.add(draft)
        draft = ""
    }

    private func load() async {
        await editor.handle(.classes)
        guard !Task.isCancelled, !buffer.isWaiting, editor.classReason == nil else { return }
        buffer.replace(editor.classNames)
    }
}

private struct StyleClassField: View {
    @Binding var draft: String
    var focused: FocusState<Bool>.Binding
    let enabled: Bool
    let onSubmit: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        TextField("Add a class", text: $draft, prompt: Text("Add a class"))
            .textFieldStyle(.plain)
            .font(OrionFont.ui(size: 13))
            .autocorrectionDisabled()
            .padding(.horizontal, OrionSpacing.xs)
            .padding(.vertical, OrionSpacing.xxs)
            .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .rect(cornerRadius: OrionRadius.small))
            .overlay {
                RoundedRectangle(cornerRadius: OrionRadius.small)
                    .strokeBorder(OrionColorRole.border.resolve(in: scheme), lineWidth: focused.wrappedValue ? OrionSize.focusBorder : OrionSize.border)
            }
            .focused(focused)
            .disabled(!enabled)
            .onSubmit(onSubmit)
            .accessibilityLabel("Add a class")
    }
}

private struct StyleChipButton: View {
    let name: String
    let enabled: Bool
    let remove: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: OrionSpacing.xxs) {
            Text(name)
                .font(OrionFont.ui(size: 12))
                .lineLimit(1)
            Button(action: remove) {
                Text("\u{00D7}")
                    .font(OrionFont.ui(size: 12, weight: .semibold))
                    .frame(minWidth: OrionSpacing.sm, minHeight: OrionSpacing.sm)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .accessibilityLabel("Remove \(name)")
        }
        .padding(.leading, OrionSpacing.xs)
        .padding(.trailing, OrionSpacing.xxs)
        .padding(.vertical, OrionSpacing.xxs)
        .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .rect(cornerRadius: OrionRadius.pill))
        .overlay {
            RoundedRectangle(cornerRadius: OrionRadius.pill)
                .strokeBorder(OrionColorRole.border.resolve(in: scheme), lineWidth: OrionSize.border)
        }
        .accessibilityElement(children: .contain)
    }
}

/// Wraps class chips onto as many lines as the panel width needs.
private struct ChipWrap: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let offered = proposal.width ?? panelContentWidth
        let width = offered.isFinite ? min(offered, panelContentWidth) : panelContentWidth
        let rows = measure(subviews, width: width)
        return CGSize(width: proposal.width ?? contentWidth(rows), height: height(of: rows))
    }

    /// The edit panel is 240pt with `OrionSpacing.sm` of padding on each side.
    private var panelContentWidth: CGFloat { 240 - OrionSpacing.sm * 2 }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let rows = measure(subviews, width: bounds.width)
        var index = 0
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            let rowHeight = row.map(\.height).max() ?? 0
            for size in row {
                subviews[index].place(
                    at: CGPoint(x: x, y: y),
                    proposal: ProposedViewSize(width: size.width, height: size.height)
                )
                x += size.width + spacing
                index += 1
            }
            y += rowHeight + spacing
        }
    }

    private func measure(_ subviews: Subviews, width: CGFloat) -> [[CGSize]] {
        var rows: [[CGSize]] = []
        var row: [CGSize] = []
        var used: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if !row.isEmpty, used + spacing + size.width > width {
                rows.append(row)
                row = []
                used = 0
            }
            row.append(size)
            used = used == 0 ? size.width : used + spacing + size.width
        }
        if !row.isEmpty { rows.append(row) }
        return rows
    }

    private func height(of rows: [[CGSize]]) -> CGFloat {
        let content = rows.reduce(CGFloat(0)) { $0 + ($1.map(\.height).max() ?? 0) }
        return content + spacing * CGFloat(max(rows.count - 1, 0))
    }

    private func contentWidth(_ rows: [[CGSize]]) -> CGFloat {
        rows.map { row in
            row.reduce(CGFloat(0)) { $0 + $1.width } + spacing * CGFloat(max(row.count - 1, 0))
        }.max() ?? 0
    }
}
