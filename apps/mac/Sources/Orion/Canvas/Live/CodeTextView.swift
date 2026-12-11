import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Colours for one pass of the code highlighter. Built from the design-system roles.
struct CodePalette: Equatable {
    var text: NSColor
    var keyword: NSColor
    var string: NSColor
    var comment: NSColor
    var number: NSColor
    var tag: NSColor
    var attribute: NSColor
    var background: NSColor

    @MainActor
    init(scheme: ColorScheme) {
        func paint(_ role: OrionColorRole) -> NSColor { NSColor(role.resolve(in: scheme)) }
        text = paint(.textPrimary)
        keyword = paint(.accent)
        string = paint(.success)
        comment = paint(.textSecondary)
        number = paint(.information)
        tag = paint(.focus)
        attribute = paint(.information)
        background = paint(.canvas)
    }

    func color(for kind: CodeToken.Kind) -> NSColor {
        switch kind {
        case .keyword: keyword
        case .string: string
        case .comment: comment
        case .number: number
        case .tag: tag
        case .attribute: attribute
        }
    }
}

/// The code editor: a plain monospaced text view with highlighting drawn on top, so undo stays text-only.
struct CodeTextView: NSViewRepresentable {
    var text: String
    var file: String
    var kind: String
    var editable: Bool
    var palette: CodePalette
    var onType: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        let width = proposal.width ?? Self.idealSize.width
        guard width.isFinite, width > 0 else { return nil }
        // A proposed height is the dock slot. Without one, stay a short editor so the file
        // itself does not become the panel's height; the panel then stretches to the dock.
        guard let height = proposal.height, height.isFinite, height > 0, height < 8_000 else {
            return CGSize(width: width, height: Self.idealSize.height)
        }
        return CGSize(width: width, height: height)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = Self.makeTextView()
        textView.delegate = context.coordinator
        let scroll = CodeScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.documentView = textView
        scroll.setContentHuggingPriority(.defaultLow, for: .horizontal)
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let textView = scroll.documentView as? NSTextView else { return }
        let coordinator = context.coordinator
        coordinator.parent = self
        (scroll as? CodeScrollView)?.fitDocument()
        textView.isEditable = editable
        textView.font = Self.font
        textView.textColor = palette.text
        textView.insertionPointColor = palette.text
        textView.backgroundColor = palette.background
        textView.typingAttributes = [.font: Self.font, .foregroundColor: palette.text]
        scroll.drawsBackground = true
        scroll.backgroundColor = palette.background
        let label = file.isEmpty ? "Code" : "Source for \(file)"
        textView.setAccessibilityLabel(label)
        if coordinator.file != file || textView.string != text {
            coordinator.replace(textView, with: text, keepingSelection: coordinator.file == file)
            coordinator.file = file
        }
        coordinator.highlight(textView)
    }

    private static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    private static let keywordFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)
    /// The size before the panel has stretched the editor to the dock.
    private static let idealSize = CGSize(width: 240, height: 220)

    /// Shared by the Paste code sheet and the Code panel. Nothing here may rewrite what is typed or pasted.
    static func makeTextView() -> NSTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        let textView = NSTextView(frame: NSRect(origin: .zero, size: idealSize), textContainer: container)
        textView.isRichText = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.importsGraphics = false
        textView.usesFontPanel = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.enabledTextCheckingTypes = 0
        textView.font = font
        textView.textContainerInset = NSSize(width: OrionSpacing.xs, height: OrionSpacing.xs)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.drawsBackground = true
        return textView
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeTextView
        var file = ""
        var suppress = false

        init(_ parent: CodeTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard !suppress, let textView = notification.object as? NSTextView else { return }
            parent.onType(textView.string)
            highlight(textView)
        }

        func replace(_ textView: NSTextView, with text: String, keepingSelection: Bool) {
            let selection = textView.selectedRange()
            suppress = true
            textView.undoManager?.disableUndoRegistration()
            textView.string = text
            textView.undoManager?.enableUndoRegistration()
            suppress = false
            guard keepingSelection else { return }
            let length = (textView.string as NSString).length
            guard selection.location <= length else { return }
            let end = min(selection.location + selection.length, length)
            textView.setSelectedRange(NSRange(location: selection.location, length: end - selection.location))
        }

        func highlight(_ textView: NSTextView) {
            guard let layout = textView.layoutManager else { return }
            if let container = textView.textContainer { layout.ensureLayout(for: container) }
            let source = textView.string
            let full = NSRange(location: 0, length: (source as NSString).length)
            layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
            layout.removeTemporaryAttribute(.font, forCharacterRange: full)
            layout.removeTemporaryAttribute(.underlineStyle, forCharacterRange: full)
            let tokens = CodeHighlighter.tokens(in: source, kind: parent.kind)
            for token in tokens {
                let range = NSRange(token.range, in: source)
                guard range.location != NSNotFound, range.location + range.length <= full.length else { continue }
                layout.addTemporaryAttribute(.foregroundColor, value: parent.palette.color(for: token.kind), forCharacterRange: range)
                if token.kind == .keyword {
                    layout.addTemporaryAttribute(.font, value: CodeTextView.keywordFont, forCharacterRange: range)
                }
                if token.kind == .attribute {
                    layout.addTemporaryAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, forCharacterRange: range)
                }
            }
        }
    }
}

/// Sizes the text to the visible editor: lines wrap, and a long file scrolls inside the box.
private final class CodeScrollView: NSScrollView {
    private var fitting = false

    override func layout() {
        super.layout()
        fitDocument()
    }

    func fitDocument() {
        guard !fitting, let textView = documentView as? NSTextView else { return }
        let visible = contentSize
        guard visible.width > 1, visible.height > 1 else { return }
        let widthOff = abs(textView.frame.width - visible.width) > 0.5
        let heightOff = abs(textView.minSize.height - visible.height) > 0.5
        guard widthOff || heightOff else { return }
        fitting = true
        if widthOff { textView.frame.size.width = visible.width }
        if heightOff { textView.minSize = NSSize(width: 0, height: visible.height) }
        fitting = false
    }
}
