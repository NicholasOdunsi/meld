import Testing
@testable import OrionAppCore

struct CodeHighlighterTests {
    @Test func keyword() {
        let source = "return const;"
        let tokens = CodeHighlighter.tokens(in: source, kind: "react")
        #expect(texts(source, tokens, .keyword) == ["return", "const"])
    }

    @Test func stringWithEscapedQuote() {
        let source = "const title = \"say \\\"hi\\\"\";"
        let tokens = CodeHighlighter.tokens(in: source, kind: "react")
        #expect(texts(source, tokens, .string) == ["\"say \\\"hi\\\"\""])
        #expect(texts(source, tokens, .keyword) == ["const"])
    }

    @Test func comment() {
        let source = "const a = 1; // const stays\n/* return */"
        let tokens = CodeHighlighter.tokens(in: source, kind: "react")
        #expect(texts(source, tokens, .comment) == ["// const stays", "/* return */"])
        #expect(texts(source, tokens, .keyword) == ["const"])
    }

    @Test func jsxTag() {
        let source = "const view = <Button className=\"go\">Hi</Button>;"
        let tokens = CodeHighlighter.tokens(in: source, kind: "react")
        #expect(texts(source, tokens, .tag) == ["Button", "Button"])
        #expect(texts(source, tokens, .attribute) == ["className"])
        #expect(texts(source, tokens, .string) == ["\"go\""])
    }

    @Test func htmlTagAndAttribute() {
        let source = "<p class=\"title\">Hi</p>"
        let tokens = CodeHighlighter.tokens(in: source, kind: "html")
        #expect(texts(source, tokens, .tag) == ["p", "p"])
        #expect(texts(source, tokens, .attribute) == ["class"])
        #expect(texts(source, tokens, .string) == ["\"title\""])
        #expect(texts(source, tokens, .keyword).isEmpty)
    }

    @Test func number() {
        let source = "const size12 = 12.5;"
        let tokens = CodeHighlighter.tokens(in: source, kind: "react")
        #expect(texts(source, tokens, .number) == ["12.5"])
    }

    private func texts(_ source: String, _ tokens: [CodeToken], _ kind: CodeToken.Kind) -> [String] {
        tokens.filter { $0.kind == kind }.map { String(source[$0.range]) }
    }
}
