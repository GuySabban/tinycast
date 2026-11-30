import Foundation

/// One suggested action from the suggest turn: a plain-text label, never an executable command.
struct LookSuggestion: Equatable, Hashable, Sendable {
    static let maxCount = 3
    static let titleLimit = 60
    static let detailLimit = 160
    static let marksPerCharacter = 4
    private static let minScanBudget = 4_096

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

    /// Strips controls, bidi overrides and excess combining marks; collapses whitespace and caps scalars.
    static func cleaned(_ text: String, limit: Int) -> String {
        guard limit > 0 else { return "" }
        let scanBudget = max(limit * 64, minScanBudget)
        var scalars = String.UnicodeScalarView()
        var kept = 0
        var scanned = 0
        var marks = 0
        var pendingSpace = false
        var hasBaseScalar = false
        var cutShort = false
        let input = text.unicodeScalars
        for index in input.indices {
            guard scanned < scanBudget else {
                cutShort = true
                break
            }
            scanned += 1
            let scalar = input[index]
            if scalar.properties.isWhitespace {
                pendingSpace = kept > 0
                marks = 0
                continue
            }
            let mark = isMark(scalar)
            let base = LookTextVisibility.isVisibleBase(scalar)
            if scalar == zeroWidthNonJoiner {
                let next = input.index(after: index)
                guard index > input.startIndex, next < input.endIndex,
                    isLetter(input[input.index(before: index)]), isLetter(input[next])
                else { continue }
            } else {
                guard base || (mark && !scalar.properties.isDefaultIgnorableCodePoint)
                    || scalar == zeroWidthJoiner || scalar == variationSelector16
                else { continue }
            }
            marks = mark ? marks + 1 : 0
            guard marks <= marksPerCharacter else { continue }
            let needed = pendingSpace ? 2 : 1
            guard kept + needed <= limit else {
                cutShort = true
                break
            }
            if pendingSpace {
                scalars.append(" ")
                kept += 1
            }
            pendingSpace = false
            hasBaseScalar = hasBaseScalar || base
            scalars.append(scalar)
            kept += 1
        }
        guard hasBaseScalar else { return "" }
        let flat = String(scalars)
        guard cutShort || flat.count > limit || flat.unicodeScalars.count > limit else { return flat }
        return truncatedWithEllipsis(flat, limit: limit)
    }

    private static let allowedSymbolSet = Set(allowedSymbols)
    private static let zeroWidthJoiner: Unicode.Scalar = "\u{200D}"
    private static let zeroWidthNonJoiner: Unicode.Scalar = "\u{200C}"
    private static let variationSelector16: Unicode.Scalar = "\u{FE0F}"

    private static func truncatedWithEllipsis(_ text: String, limit: Int) -> String {
        let maxPrefix = max(0, limit - 1)
        var result = ""
        var scalarCount = 0
        var graphemeCount = 0
        for character in text {
            let charScalars = character.unicodeScalars.count
            guard graphemeCount + 1 <= maxPrefix, scalarCount + charScalars <= maxPrefix else { break }
            result.append(character)
            graphemeCount += 1
            scalarCount += charScalars
        }
        if result.unicodeScalars.last == zeroWidthNonJoiner { result.unicodeScalars.removeLast() }
        let trimmed = result.trimmingCharacters(in: .whitespaces)
        return trimmed.unicodeScalars.contains(where: LookTextVisibility.isVisibleBase) ? trimmed + "…" : ""
    }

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

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        guard LookTextVisibility.isVisibleBase(scalar) else { return false }
        return switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: false
        }
    }
}
