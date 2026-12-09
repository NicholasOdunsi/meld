import Foundation

/// One coloured span in a screen's source. Ranges point into the string passed to `CodeHighlighter`.
public struct CodeToken: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case keyword, string, comment, number, tag, attribute
    }

    public var range: Range<String.Index>
    public var kind: Kind

    public init(range: Range<String.Index>, kind: Kind) {
        self.range = range
        self.kind = kind
    }
}

/// Regex highlighter for JS, TSX and HTML. Enough for the code panel; not a parser.
public enum CodeHighlighter {
    /// `kind` is the screen kind (`react` or `html`) or `css` for a stylesheet.
    public static func tokens(in source: String, kind: String) -> [CodeToken] {
        let words = keywords(for: kind)
        let patterns = Patterns()
        var tokens: [CodeToken] = []
        var index = source.startIndex
        while index < source.endIndex {
            let ch = source[index]
            if ch.isWhitespace {
                index = source.index(after: index)
                continue
            }
            if ch == "/", let range = commentRange(in: source, from: index, patterns: patterns) {
                tokens.append(CodeToken(range: range, kind: .comment))
                index = range.upperBound
                continue
            }
            if isQuote(ch), let range = stringRange(in: source, from: index, patterns: patterns) {
                tokens.append(CodeToken(range: range, kind: .string))
                index = range.upperBound
                continue
            }
            if ch == "<", shouldOpenTag(in: source, at: index), consumeTag(in: source, from: &index, into: &tokens, patterns: patterns) {
                continue
            }
            if isDigit(ch), let range = prefix(source, index, patterns.number) {
                tokens.append(CodeToken(range: range, kind: .number))
                index = range.upperBound
                continue
            }
            if isIdentStart(ch), let range = prefix(source, index, patterns.identifier) {
                if words.contains(String(source[range])) {
                    tokens.append(CodeToken(range: range, kind: .keyword))
                }
                index = range.upperBound
                continue
            }
            index = source.index(after: index)
        }
        return tokens
    }

    private static func keywords(for kind: String) -> Set<String> {
        kind == "css" ? [] : scriptKeywords
    }

    /// `Array<String>` is a generic, not a tag. A closing tag still counts after a letter (`Hi</Button>`).
    private static func shouldOpenTag(in source: String, at index: String.Index) -> Bool {
        let next = source.index(after: index)
        if next < source.endIndex, source[next] == "/" { return true }
        guard index > source.startIndex else { return true }
        return !isIdentPart(source[source.index(before: index)])
    }

    private static func commentRange(in source: String, from index: String.Index, patterns: Patterns) -> Range<String.Index>? {
        if let range = prefix(source, index, patterns.lineComment) { return range }
        if let range = prefix(source, index, patterns.blockComment) { return range }
        if source[index...].hasPrefix("/*") { return index..<source.endIndex }
        return nil
    }

    private static func stringRange(in source: String, from index: String.Index, patterns: Patterns) -> Range<String.Index>? {
        let pattern: Regex<Substring>
        switch source[index] {
        case "\"": pattern = patterns.doubleString
        case "'": pattern = patterns.singleString
        case "`": pattern = patterns.templateString
        default: return nil
        }
        return prefix(source, index, pattern)
    }

    /// Reads a `<Tag` or `</Tag`, then attributes and quoted values up to the matching `>`.
    private static func consumeTag(
        in source: String, from index: inout String.Index, into tokens: inout [CodeToken], patterns: Patterns
    ) -> Bool {
        guard let range = prefix(source, index, patterns.tagStart) else { return false }
        let name = source[range].drop(while: { $0 == "<" || $0 == "/" })
        guard !name.isEmpty else { return false }
        tokens.append(CodeToken(range: name.startIndex..<name.endIndex, kind: .tag))
        index = range.upperBound
        consumeTagBody(in: source, from: &index, into: &tokens, patterns: patterns)
        return true
    }

    private static func consumeTagBody(
        in source: String, from index: inout String.Index, into tokens: inout [CodeToken], patterns: Patterns
    ) {
        var depth = 0
        while index < source.endIndex {
            let start = index
            let ch = source[index]
            if ch == "{" {
                depth += 1
                index = source.index(after: index)
            } else if ch == "}" {
                if depth > 0 { depth -= 1 }
                index = source.index(after: index)
            } else if depth > 0 {
                index = source.index(after: index)
            } else if ch == ">" {
                index = source.index(after: index)
                return
            } else if isQuote(ch), let range = stringRange(in: source, from: index, patterns: patterns) {
                tokens.append(CodeToken(range: range, kind: .string))
                index = range.upperBound
            } else if isAttrStart(ch), let range = prefix(source, index, patterns.attributeName) {
                let after = skipSpaces(source, from: range.upperBound)
                if after == source.endIndex || source[after] == "=" || source[after] == ">" || source[after] == "/" {
                    tokens.append(CodeToken(range: range, kind: .attribute))
                }
                index = range.upperBound
            } else {
                index = source.index(after: index)
            }
            if index == start, start < source.endIndex { index = source.index(after: start) }
        }
    }

    private static func prefix(_ source: String, _ index: String.Index, _ pattern: Regex<Substring>) -> Range<String.Index>? {
        guard let match = source[index...].prefixMatch(of: pattern), match.range.upperBound > index else { return nil }
        return match.range
    }

    private static func skipSpaces(_ source: String, from index: String.Index) -> String.Index {
        var index = index
        while index < source.endIndex, source[index].isWhitespace {
            index = source.index(after: index)
        }
        return index
    }

    private static func isQuote(_ ch: Character) -> Bool { ch == "\"" || ch == "'" || ch == "`" }
    private static func isDigit(_ ch: Character) -> Bool { ch >= "0" && ch <= "9" }
    private static func isIdentStart(_ ch: Character) -> Bool { ch.isLetter || ch == "_" || ch == "$" }
    private static func isIdentPart(_ ch: Character) -> Bool { isIdentStart(ch) || isDigit(ch) }
    private static func isAttrStart(_ ch: Character) -> Bool { ch.isLetter || ch == "_" || ch == ":" }

    /// Built per call. `Regex` is not `Sendable`, so these stay off the shared static storage.
    private struct Patterns {
        let lineComment: Regex<Substring> = ##///[^\n]*/##
        let blockComment: Regex<Substring> = ##//\*[\s\S]*?\*//##
        let doubleString: Regex<Substring> = ##/"(?:\\.|[^"\\\n])*"?/##
        let singleString: Regex<Substring> = ##/'(?:\\.|[^'\\\n])*'?/##
        let templateString: Regex<Substring> = ##/`(?:\\.|[^`\\])*`?/##
        let number: Regex<Substring> = ##/\d+(?:\.\d+)?/##
        let identifier: Regex<Substring> = ##/[A-Za-z_$][A-Za-z0-9_$]*/##
        let tagStart: Regex<Substring> = ##/<\/?[A-Za-z][A-Za-z0-9:._-]*/##
        let attributeName: Regex<Substring> = ##/[A-Za-z_:][A-Za-z0-9_:.-]*/##
    }

    private static let scriptKeywords: Set<String> = [
        "as", "async", "await", "break", "case", "catch", "class", "const", "continue",
        "debugger", "default", "delete", "do", "else", "enum", "export", "extends",
        "false", "finally", "for", "from", "function", "if", "implements", "import",
        "in", "instanceof", "interface", "let", "new", "null", "of", "package", "private",
        "protected", "public", "return", "static", "super", "switch", "this", "throw",
        "true", "try", "typeof", "undefined", "var", "void", "while", "with", "yield",
        "type", "readonly", "infer", "keyof", "asserts", "satisfies", "namespace",
        "declare", "abstract", "override", "is",
    ]
}
