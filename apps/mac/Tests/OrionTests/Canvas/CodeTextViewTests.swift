import AppKit
import Testing
@testable import Orion

@MainActor
struct CodeTextViewTests {
    @Test func theEditorNeverRewritesCode() {
        let textView = CodeTextView.makeTextView()
        #expect(!textView.isAutomaticQuoteSubstitutionEnabled)
        #expect(!textView.isAutomaticDashSubstitutionEnabled)
        #expect(!textView.isAutomaticTextReplacementEnabled)
        #expect(!textView.isAutomaticSpellingCorrectionEnabled)
        #expect(!textView.isAutomaticLinkDetectionEnabled)
        #expect(!textView.isAutomaticDataDetectionEnabled)
        #expect(!textView.isAutomaticTextCompletionEnabled)
        #expect(!textView.isContinuousSpellCheckingEnabled)
        #expect(!textView.isGrammarCheckingEnabled)
        #expect(!textView.smartInsertDeleteEnabled)
        #expect(textView.enabledTextCheckingTypes == 0)
        #expect(!textView.isRichText)
    }

    @Test func typedQuotesAndDashesStayAsTyped() {
        let textView = CodeTextView.makeTextView()
        let code = "const s = \"a\" + 'b'; // -- ... https://example.com (c)"
        textView.insertText(code, replacementRange: NSRange(location: 0, length: 0))
        #expect(textView.string == code)
    }
}
