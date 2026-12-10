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

    func makeNSView(context: Context) -> NSScrollView {
        let textView = Self.makeTextView()
        textView.delegate = context.coordinator
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.documentView = textView
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let textView = scroll.documentView as? NSTextView else { return }
        let coordinator = context.coordinator
        coordinator.parent = self
        let width = scroll.contentSize.width
        if width > 1, abs(textView.frame.width - width) > 0.5 {
            textView.frame.size.width = width
        }
        textView.isEditable = editable
        textView.font = Self.font
        textView.textColor = palette.text
        textView.insertionPointColor = palette.text
        textView.backgroundColor = palette.background
        textView.typingAttributes = [.font: Self.font, .foregroundColor: palette.text]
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

    /// Shared by the Paste code sheet and the Code panel. Nothing here may rewrite what is typed or pasted.
    static func makeTextView() -> NSTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 240, height: 220), textContainer: container)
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
