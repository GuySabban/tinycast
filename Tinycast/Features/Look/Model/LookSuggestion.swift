import Foundation

/// One suggested action from the suggest turn: a plain-text label, never an executable command.
struct LookSuggestion: Equatable, Hashable, Sendable {
    static let maxCount = 3
    static let titleLimit = 60
    static let detailLimit = 160
    static let marksPerCharacter = 4
    static let scalarsPerCharacter = 16

    static let allowedSymbols = [
        "doc.on.doc", "text.alignleft", "character.book.closed", "calendar",
        "envelope", "link", "map", "bell", "safari",
    ]

    static let outputSchema: JSONValue = .object([
        "type": .string("object"),
        "additionalProperties": .bool(false),
        "required": .array([.string("suggestions")]),
        "properties": .object([
            "suggestions": .object([
                "type": .string("array"),
                "maxItems": .number(Double(maxCount)),
                "items": .object([
                    "type": .string("object"),
                    "additionalProperties": .bool(false),
                    "required": .array([.string("title"), .string("symbol"), .string("detail")]),
                    "properties": .object([
                        "title": .object(["type": .string("string")]),
                        "symbol": .object([
                            "type": .string("string"),
                            "enum": .array(allowedSymbols.map(JSONValue.string)),
                        ]),
                        "detail": .object(["type": .string("string")]),
                    ]),
                ]),
            ]),
        ]),
    ])

    let title: String
    let symbol: String
    let detail: String

    /// Drops malformed JSON, unknown fields, unknown symbols and blanks; caps count and lengths.
    static func parse(_ raw: String) -> [LookSuggestion] {
        let candidate = unwrapSingleFence(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        guard let root = JSONValue(data: Data(candidate.utf8))?.objectValue,
            root.count == 1,
            let items = root["suggestions"]?.arrayValue
        else { return [] }

        var parsed: [LookSuggestion] = []
        for item in items {
            guard parsed.count < maxCount else { break }
            guard let fields = item.objectValue, fields.count == 3,
                let rawTitle = fields["title"]?.stringValue,
                let symbol = fields["symbol"]?.stringValue,
                let rawDetail = fields["detail"]?.stringValue,
                allowedSymbolSet.contains(symbol)
            else { continue }
            let title = cleaned(rawTitle, limit: titleLimit)
            let detail = cleaned(rawDetail, limit: detailLimit)
            guard !title.isEmpty, !detail.isEmpty else { continue }
            parsed.append(LookSuggestion(title: title, symbol: symbol, detail: detail))
        }
        return parsed
    }

    /// Strips controls, bidi overrides and excess combining marks; collapses whitespace and caps length.
    static func cleaned(_ text: String, limit: Int) -> String {
        guard limit > 0 else { return "" }
        let budget = limit * scalarsPerCharacter
        var scalars = String.UnicodeScalarView()
        var kept = 0
        var marks = 0
        var pendingSpace = false
        var cutShort = false
        for scalar in text.unicodeScalars {
            guard kept < budget else {
                cutShort = true
                break
            }
            if scalar.properties.isWhitespace {
                pendingSpace = kept > 0
                marks = 0
                continue
            }
            guard isVisible(scalar) else { continue }
            marks = isMark(scalar) ? marks + 1 : 0
            guard marks <= marksPerCharacter else { continue }
            if pendingSpace {
                scalars.append(" ")
                kept += 1
            }
            pendingSpace = false
            scalars.append(scalar)
            kept += 1
        }
        let flat = String(scalars)
        guard cutShort || flat.count > limit else { return flat }
        let room = flat.count > limit ? limit - 1 : flat.count
        let shortened = flat.prefix(room).trimmingCharacters(in: .whitespaces)
        return String(shortened.prefix(limit - 1)) + "…"
    }

    private static let allowedSymbolSet = Set(allowedSymbols)
    private static let zeroWidthJoiner: Unicode.Scalar = "\u{200D}"

    private static func unwrapSingleFence(_ text: String) -> String {
        guard text.hasPrefix("```"), text.hasSuffix("```"),
            let firstNewline = text.firstIndex(of: "\n")
        else { return text }
        let opening = text[..<firstNewline].trimmingCharacters(in: .whitespacesAndNewlines)
        guard opening == "```" || opening == "```json" else { return text }
        let afterOpen = text.index(after: firstNewline)
        let closeStart = text.index(text.endIndex, offsetBy: -3)
        guard afterOpen <= closeStart else { return text }
        return String(text[afterOpen..<closeStart]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: true
        default: false
        }
    }

    private static func isVisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .surrogate, .privateUse, .unassigned: false
        case .format: scalar == zeroWidthJoiner
        default: true
        }
    }
}
