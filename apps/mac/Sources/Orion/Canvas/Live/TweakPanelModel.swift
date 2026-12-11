import OrionAppCore

/// The rows a picked element offers, in the live field order. The build preview edit panel uses these.
struct TweakPanelModel {
    enum Row: Equatable {
        case text(index: Int, value: String)
        case colour(field: String, value: String?)
        case number(field: String, value: String?, unit: String)
        case weight(String?)
        case family(String?)
        case readOnly(field: String)

        var field: String {
            switch self {
            case .text: "text"
            case .colour(let field, _), .number(let field, _, _), .readOnly(let field): field
            case .weight: "fontWeight"
            case .family: "fontFamily"
            }
        }

        var id: String {
            if case .text(let index, _) = self { "text-\(index)" } else { field }
        }
    }

    static let fieldOrder = [
        "text", "color", "backgroundColor", "fontSize", "fontWeight", "fontFamily",
        "padding", "gap", "borderRadius", "width", "height",
    ]

    let label: String
    let rows: [Row]

    init(fields: [String: FieldState]?, label: String) {
        self.label = label
        self.rows = Self.rows(from: fields)
    }

    private static let numberUnits = [
        "fontSize": "px", "padding": "px", "gap": "px", "borderRadius": "px", "width": "px", "height": "px",
    ]

    private static func rows(from fields: [String: FieldState]?) -> [Row] {
        guard let fields else { return [] }
        var rows: [Row] = []
        for field in fieldOrder {
            guard let state = fields[field] else { continue }
            if !state.editable {
                rows.append(.readOnly(field: field))
                continue
            }
            switch field {
            case "text":
                appendText(state, to: &rows)
            case "color", "backgroundColor":
                rows.append(.colour(field: field, value: state.value))
            case "fontWeight":
                rows.append(.weight(state.value))
            case "fontFamily":
                rows.append(.family(state.value))
            default:
                if let unit = numberUnits[field] {
                    rows.append(.number(field: field, value: state.value, unit: unit))
                }
            }
        }
        return rows
    }

    /// One row per run, at most eight. A single value is the first run.
    private static func appendText(_ state: FieldState, to rows: inout [Row]) {
        let runs = state.runs ?? []
        if runs.isEmpty {
            rows.append(.text(index: 0, value: state.value ?? ""))
            return
        }
        for (index, value) in runs.prefix(8).enumerated() {
            rows.append(.text(index: index, value: value))
        }
    }
}
