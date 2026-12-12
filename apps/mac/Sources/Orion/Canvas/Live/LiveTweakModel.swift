import Foundation
import OrionAppCore

/// What the live tweak panel shows for one picked element: only the controls that matter for it, each filled
/// with what the page drew. Pure, so the choices are tested without a view.
///
/// Values come from the frame's computed style first (what you see), then the source (what is written).
/// A field the source can't change (no edit path) or whose value isn't known is left out, never shown empty.
/// Mirrors `displayValues` in `apps/web/src/features/canvas-excalidraw/live/inspector-values.ts`.
struct LiveTweakModel: Equatable {
    enum Kind: Equatable {
        /// Words: content, typography and colour. A text element drawn as a box (a button) also gets box controls.
        case text
        /// A container: layout, fill and radius.
        case box
        /// A picture: size and radius.
        case image
    }

    struct TextRun: Equatable {
        let index: Int
        let value: String
    }

    /// The font menu. `key` is the menu choice the stack matches; `name` is the first real font in it.
    struct Font: Equatable {
        let key: String
        /// Nil when the stack only holds generic keywords, so the menu choice names it.
        let name: String?
    }

    static let weights: [(value: String, label: String)] = [
        ("300", "Light"), ("400", "Regular"), ("500", "Medium"), ("600", "Semibold"), ("700", "Bold"), ("800", "Extra bold"),
    ]
    static let families: [(value: String, label: String)] = [("sans", "Sans"), ("serif", "Serif"), ("mono", "Mono")]
    /// `FAMILY_STACKS` in `packages/screen-runtime/src/edit/style.ts`.
    static let familyStacks = [
        "sans": "ui-sans-serif, system-ui, sans-serif",
        "serif": "ui-serif, Georgia, serif",
        "mono": "ui-monospace, SFMono-Regular, Menlo, monospace",
    ]
    private static let imageTags: Set<String> = ["img", "picture", "video", "svg", "canvas", "image"]

    let kind: Kind
    let texts: [TextRun]
    let font: Font?
    let fontSize: Double?
    let fontWeight: String?
    let color: String?
    /// Shown for boxes. Nil inside means no fill (transparent).
    let fill: String??
    let width: Double?
    let height: Double?
    let padding: Double?
    let gap: Double?
    let radius: Double?

    init(fields: [String: FieldState]?, computed: LiveComputed?, tag: String?) {
        let fields = fields ?? [:]
        func editable(_ field: String) -> FieldState? {
            guard let state = fields[field], state.editable else { return nil }
            return state
        }
        func number(_ field: String, computed value: String?) -> Double? {
            guard let state = editable(field) else { return nil }
            return value.flatMap(Self.plainNumber) ?? state.value.flatMap(Self.plainNumber)
        }

        let textState = fields["text"]
        let hasText = textState.map { state in
            !(state.runs ?? []).isEmpty || !(state.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? false
        let lowerTag = tag?.lowercased() ?? ""
        let kind: Kind = Self.imageTags.contains(lowerTag) ? .image : hasText ? .text : .box
        self.kind = kind

        let background = computed.map { Self.hex(fromCSS: $0.backgroundColor) } ?? editable("backgroundColor")?.value.flatMap(Self.hex(fromCSS:))
        let paddingValue = number("padding", computed: computed?.padding)
        let radiusValue = number("borderRadius", computed: computed?.borderRadius)
        let laysOutChildren = computed.map { $0.display.contains("flex") || $0.display.contains("grid") } ?? false
        // Text that is drawn as a box (a filled button, a padded tag) also gets the box controls.
        let drawnAsBox = background != nil || (paddingValue ?? 0) > 0 || (radiusValue ?? 0) > 0
        let boxControls = kind == .box || (kind == .text && drawnAsBox)

        if kind == .text, let state = editable("text") {
            let runs = state.runs ?? []
            if runs.isEmpty {
                texts = state.value.map { [TextRun(index: 0, value: $0)] } ?? []
            } else {
                texts = runs.prefix(8).enumerated().map { TextRun(index: $0.offset, value: $0.element) }
            }
        } else {
            texts = []
        }

        if kind == .text {
            let family = editable("fontFamily").flatMap { state in computed?.fontFamily ?? state.value }
            font = family.flatMap(Self.font(forStack:))
            fontSize = number("fontSize", computed: computed?.fontSize)
            fontWeight = editable("fontWeight").flatMap { state in
                (computed?.fontWeight ?? state.value).flatMap(Self.nearestWeight)
            }
            color = editable("color").flatMap { state in
                computed.map { Self.hex(fromCSS: $0.color) } ?? state.value.flatMap(Self.hex(fromCSS:))
            }
        } else {
            font = nil
            fontSize = nil
            fontWeight = nil
            color = nil
        }

        if boxControls, editable("backgroundColor") != nil, computed != nil || background != nil {
            // A text element only shows its fill when it has one; a box shows None so one can be added.
            fill = kind == .box || background != nil ? .some(background) : nil
        } else {
            fill = nil
        }
        let sized = kind == .image || boxControls
        width = sized ? number("width", computed: computed?.width) : nil
        height = sized ? number("height", computed: computed?.height) : nil
        padding = boxControls ? paddingValue : nil
        gap = boxControls && laysOutChildren ? number("gap", computed: computed?.gap) : nil
        radius = kind == .image || boxControls ? radiusValue : nil
    }

    var showsContent: Bool { !texts.isEmpty }
    var showsTypography: Bool { font != nil || fontSize != nil || fontWeight != nil }
    var showsColor: Bool { color != nil }
    var showsLayout: Bool { width != nil || height != nil || padding != nil || gap != nil }
    var showsFill: Bool { fill != nil }
    var showsRadius: Bool { radius != nil }
    /// Nothing the panel can change.
    var isEmpty: Bool { !showsContent && !showsTypography && !showsColor && !showsLayout && !showsFill && !showsRadius }

    // MARK: - Values

    private static let tagNames: [String: String] = [
        "li": "List item", "ul": "List", "ol": "List", "img": "Image", "picture": "Image", "svg": "Icon",
        "video": "Video", "canvas": "Canvas", "button": "Button", "a": "Link", "p": "Paragraph", "span": "Text",
        "h1": "Heading", "h2": "Heading", "h3": "Heading", "h4": "Heading", "h5": "Heading", "h6": "Heading",
        "header": "Header", "footer": "Footer", "nav": "Navigation", "form": "Form", "input": "Input",
        "label": "Label", "table": "Table", "section": "Section", "main": "Main", "article": "Article", "aside": "Sidebar",
    ]

    /// The page labels an element with no text by its tag ("li", "div"). Those read as plain names instead.
    /// A component name ("Card") and real text are kept as they are.
    static func displayName(label: String, tag: String?) -> String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        guard !trimmed.isEmpty, trimmed == lower else { return trimmed }
        let isTagName: Bool
        if let tag {
            isTagName = lower == tag.lowercased()
        } else {
            isTagName = tagNames[lower] != nil || lower == "div"
        }
        guard isTagName || lower == "element" else { return trimmed }
        return tagNames[lower] ?? "Box"
    }

    /// "16", "12.5" or "16px" as a number. Anything else (auto, %, em) is nil.
    static func plainNumber(_ raw: String) -> Double? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasSuffix("px") { text = String(text.dropLast(2)).trimmingCharacters(in: .whitespaces) }
        guard text.wholeMatch(of: /-?(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)/) != nil, let value = Double(text), value.isFinite else { return nil }
        return value
    }

    /// A number as the source wants it: whole numbers without a decimal point.
    static func numberText(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return String(rounded)
    }

    /// `#rgb`, `#rrggbb`, `#rrggbbaa` or `rgb()`/`rgba()` as `#rrggbb`. Nil for a transparent or unreadable colour.
    static func hex(fromCSS css: String) -> String? {
        let text = css.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("#") { return normalizedHex(text) }
        guard let match = text.wholeMatch(of: /rgba?\(\s*([0-9.]+)\s*[, ]\s*([0-9.]+)\s*[, ]\s*([0-9.]+)\s*(?:[,\/]\s*([0-9.]+%?)\s*)?\)/),
              let red = Double(match.1), let green = Double(match.2), let blue = Double(match.3) else { return nil }
        if let alpha = match.4 {
            let amount = Double(alpha.hasSuffix("%") ? String(alpha.dropLast()) : String(alpha))
            if amount == 0 { return nil }
        }
        func channel(_ value: Double) -> String {
            let byte = Int(min(255, max(0, value.rounded())))
            let digits = String(byte, radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }
        return "#" + channel(red) + channel(green) + channel(blue)
    }

    /// `#rrggbb` from a typed or picked hex. Alpha is dropped: the page takes plain `#rrggbb`.
    static func normalizedHex(_ value: String) -> String? {
        var digits = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard digits.hasPrefix("#") else { return nil }
        digits.removeFirst()
        guard digits.allSatisfy(\.isHexDigit) else { return nil }
        switch digits.count {
        case 3: return "#" + digits.map { "\($0)\($0)" }.joined()
        case 6: return "#" + digits
        case 8:
            guard !digits.hasSuffix("00") else { return nil }
            return "#" + digits.prefix(6)
        default: return nil
        }
    }

    /// The nearest weight the menu offers.
    static func nearestWeight(_ value: String) -> String? {
        guard let number = Double(value.trimmingCharacters(in: .whitespacesAndNewlines)), number.isFinite else { return nil }
        return weights.min { abs((Double($0.value) ?? 0) - number) < abs((Double($1.value) ?? 0) - number) }?.value
    }

    private static let monoNames: Set<String> = [
        "ui-monospace", "monospace", "menlo", "consolas", "courier", "courier new", "sf mono", "sfmono-regular", "monaco",
    ]
    private static let serifNames: Set<String> = ["ui-serif", "serif", "georgia", "times", "times new roman", "cambria", "garamond"]
    private static let genericKeys: [String: String] = [
        "monospace": "mono", "ui-monospace": "mono", "serif": "serif", "ui-serif": "serif",
        "sans-serif": "sans", "ui-sans-serif": "sans", "system-ui": "sans",
    ]
    private static let genericNames: Set<String> = [
        "ui-monospace", "ui-sans-serif", "ui-serif", "ui-rounded", "system-ui", "-apple-system", "blinkmacsystemfont",
        "sans-serif", "serif", "monospace",
    ]

    /// The menu choice a font stack (or a menu key) matches, and the first real font in it.
    static func font(forStack stack: String) -> Font? {
        let clean = stack.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        if familyStacks[clean] != nil { return Font(key: clean, name: nil) }
        let names = clean.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")).trimmingCharacters(in: .whitespaces)
        }
        let realName = names.first { !$0.isEmpty && !genericNames.contains($0.lowercased()) }
        return Font(key: familyKey(names), name: realName)
    }

    private static func familyKey(_ names: [String]) -> String {
        let first = names.first?.lowercased() ?? ""
        if monoNames.contains(first) { return "mono" }
        if serifNames.contains(first) { return "serif" }
        for name in names.reversed() {
            if let key = genericKeys[name.lowercased()] { return key }
        }
        return "sans"
    }
}
