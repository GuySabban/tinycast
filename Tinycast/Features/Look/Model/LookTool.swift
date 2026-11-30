import Foundation

/// Every Spotcast-owned tool Look can expose in its act turn, with its schema, tier and validator.
enum LookTool: String, CaseIterable, Hashable, Sendable {
    case copyText = "copy_text"
    case calendarDraftEvent = "calendar_draft_event"
    case mailDraft = "mail_draft"
    case openURL = "open_url"
    case mapsDirections = "maps_directions"
    case reminderCreate = "reminder_create"
    case calendarRead = "calendar_read"
    case calendarCreateEvent = "calendar_create_event"
    case calendarChangeEvent = "calendar_change_event"
    case safariReadTab = "safari_read_tab"
    case safariOpenTab = "safari_open_tab"
    case mailReadSelected = "mail_read_selected"
    case mailSend = "mail_send"

    enum Tier: String, Equatable, Sendable {
        case handOver
        case change
    }

    enum Invocation: Equatable, Sendable {
        case copyText(text: String)
        case calendarDraftEvent(
            title: String, start: Date, durationMinutes: Int, location: String?, notes: String?)
        case mailDraft(to: [String], subject: String?, body: String?, url: URL)
        case openURL(url: URL)
        case mapsDirections(destination: String, url: URL)
        case reminderCreate(title: String, due: Date?, notes: String?)
        case calendarRead(start: Date, end: Date)
        case calendarCreateEvent(
            title: String, start: Date, durationMinutes: Int, location: String?, notes: String?)
        case calendarChangeEvent(
            eventID: String, title: String?, start: Date?, durationMinutes: Int?,
            location: String?, notes: String?)
        case safariReadTab
        case safariOpenTab(url: URL)
        case mailReadSelected
        case mailSend(to: [String], subject: String, body: String)
    }

    enum ValidationError: Error, Equatable, Sendable {
        case unknownTool(String)
        case invalidJSON
        case expectedObject
        case unknownField(String)
        case missingField(String)
        case wrongType(field: String, expected: String)
        case emptyValue(field: String)
        case tooLong(field: String, max: Int)
        case tooManyItems(field: String, max: Int)
        case invalidCharacters(field: String)
        case invalidURL(field: String)
        case invalidEmail(field: String)
        case invalidDate(field: String)
        case dateOutOfRange(field: String)
        case valueOutOfRange(field: String)
        case invalidRange(String)
        case noChanges

        var modelMessage: String {
            switch self {
            case .unknownTool(let name): "Unknown or unavailable tool: \(name)."
            case .invalidJSON: "Tool arguments must be valid JSON."
            case .expectedObject: "Tool arguments must be a JSON object."
            case .unknownField(let field): "Unknown field: \(field)."
            case .missingField(let field): "Missing required field: \(field)."
            case .wrongType(let field, let expected): "Field \(field) must be a \(expected)."
            case .emptyValue(let field): "Field \(field) cannot be empty."
            case .tooLong(let field, let max): "Field \(field) exceeds \(max) characters."
            case .tooManyItems(let field, let max): "Field \(field) exceeds \(max) items."
            case .invalidCharacters(let field): "Field \(field) contains disallowed control characters."
            case .invalidURL(let field): "Field \(field) must be a valid http or https URL."
            case .invalidEmail(let field): "Field \(field) contains an invalid email address."
            case .invalidDate(let field): "Field \(field) must be an ISO 8601 date-time with timezone."
            case .dateOutOfRange(let field): "Field \(field) is outside the allowed date range."
            case .valueOutOfRange(let field): "Field \(field) is outside the allowed range."
            case .invalidRange(let reason): "Invalid range: \(reason)."
            case .noChanges: "At least one field must be provided."
            }
        }
    }

    struct Bounds: Equatable, Sendable {
        enum Decision: Equatable, Sendable {
            case allowed
            case callLimitReached
            case timedOut
        }

        static let standard = Bounds(maxCalls: 8, maxDuration: 60)

        let maxCalls: Int
        let maxDuration: TimeInterval

        func check(completedCalls: Int, elapsed: TimeInterval) -> Decision {
            guard elapsed.isFinite, elapsed >= 0, elapsed < maxDuration else { return .timedOut }
            guard completedCalls >= 0, completedCalls < maxCalls else { return .callLimitReached }
            return .allowed
        }
    }

    static let tierATools: [LookTool] = [
        .copyText,
        .calendarDraftEvent,
        .mailDraft,
        .openURL,
        .mapsDirections,
    ]

    static let tierBTools: [LookTool] = [.calendarRead, .calendarCreateEvent, .reminderCreate]

    static let actTools: [LookTool] = tierATools + tierBTools

    static let copyTextLimit = 10_000
    static let titleLimit = 200
    static let locationLimit = 300
    static let destinationLimit = 300
    static let notesLimit = 2_000
    static let draftNotesLimit = 280
    static let changeNotesLimit = 500
    static let changeNotesMaxLines = 8
    static let draftNotesMaxLines = 4
    static let subjectLimit = 200
    static let bodyLimit = 8_000
    static let eventIDLimit = 200
    static let maxRecipients = 10
    static let defaultDurationMinutes = 30
    static let durationRange = 5...720
    static let maxReadSpanSeconds: TimeInterval = 90 * 86_400
    static let maxPastDateSeconds: TimeInterval = 366 * 86_400
    static let maxFutureDateSeconds: TimeInterval = 5 * 366 * 86_400

    var tier: Tier {
        switch self {
        case .copyText, .calendarDraftEvent, .mailDraft, .openURL, .mapsDirections: .handOver
        case .reminderCreate, .calendarRead, .calendarCreateEvent, .calendarChangeEvent,
            .safariReadTab, .safariOpenTab, .mailReadSelected, .mailSend: .change
        }
    }

    /// Tier B always asks; open_url also asks because query strings can exfiltrate screen text (T29).
    var requiresConfirmation: Bool {
        tier == .change || self == .openURL
    }

    var description: String {
        switch self {
        case .copyText: "Copy plain text to the clipboard."
        case .calendarDraftEvent: "Open the calendar event editor prefilled with title, start, and duration."
        case .mailDraft: "Open an unsent email draft in the default mail app."
        case .openURL: "Open an http or https URL in the default browser after confirmation."
        case .mapsDirections: "Open Apple Maps with directions to an address or place."
        case .reminderCreate: "Create a reminder in Apple Reminders."
        case .calendarRead:
            "Read the title, start, end and all-day flag of up to 50 calendar events in a date range; the person is asked first."
        case .calendarCreateEvent: "Save a new event directly to the calendar."
        case .calendarChangeEvent: "Edit an existing calendar event by its identifier."
        case .safariReadTab: "Read the URL, title, and visible text of the front Safari tab."
        case .safariOpenTab: "Open an http or https URL in a new Safari tab."
        case .mailReadSelected: "Read the currently selected message in Apple Mail."
        case .mailSend: "Send an email through Apple Mail."
        }
    }

    var aiTool: AITool {
        AITool(name: rawValue, description: description, parameters: inputSchema, origin: "look")
    }

    var inputSchema: JSONValue {
        switch self {
        case .copyText:
            Self.objectSchema(
                properties: ["text": .object([
                    "type": .string("string"), "description": .string("Plain text to put on the clipboard."),
                    "minLength": .number(1), "maxLength": .number(Double(Self.copyTextLimit)),
                ])],
                required: ["text"])
        case .calendarDraftEvent, .calendarCreateEvent:
            Self.objectSchema(
                properties: [
                    "title": .object(["type": .string("string")]),
                    "start": .object(["type": .string("string")]),
                    "duration_minutes": .object(["type": .string("integer")]),
                    "location": .object(["type": .string("string")]),
                    "notes": .object(["type": .string("string")]),
                ],
                required: ["title", "start"])
        case .mailDraft:
            Self.objectSchema(
                properties: [
                    "to": .object(["type": .string("array"), "items": .object(["type": .string("string")])]),
                    "subject": .object(["type": .string("string")]),
                    "body": .object(["type": .string("string")]),
                ],
                required: [])
        case .openURL, .safariOpenTab:
            Self.objectSchema(
                properties: ["url": .object(["type": .string("string")])],
                required: ["url"])
        case .mapsDirections:
            Self.objectSchema(
                properties: ["destination": .object(["type": .string("string")])],
                required: ["destination"])
        case .reminderCreate:
            Self.objectSchema(
                properties: [
                    "title": .object(["type": .string("string")]),
                    "due": .object(["type": .string("string")]),
                    "notes": .object(["type": .string("string")]),
                ],
                required: ["title"])
        case .calendarRead:
            Self.objectSchema(
                properties: [
                    "start": .object(["type": .string("string")]),
                    "end": .object(["type": .string("string")]),
                ],
                required: ["start", "end"])
        case .calendarChangeEvent:
            Self.objectSchema(
                properties: [
                    "event_id": .object(["type": .string("string")]),
                    "title": .object(["type": .string("string")]),
                    "start": .object(["type": .string("string")]),
                    "duration_minutes": .object(["type": .string("integer")]),
                    "location": .object(["type": .string("string")]),
                    "notes": .object(["type": .string("string")]),
                ],
                required: ["event_id"])
        case .safariReadTab, .mailReadSelected:
            Self.objectSchema(properties: [:], required: [])
        case .mailSend:
            Self.objectSchema(
                properties: [
                    "to": .object(["type": .string("array"), "items": .object(["type": .string("string")])]),
                    "subject": .object(["type": .string("string")]),
                    "body": .object(["type": .string("string")]),
                ],
                required: ["to", "subject", "body"])
        }
    }

    static func validate(
        name: String, argumentsJSON: String,
        allowed: Set<LookTool>, now: Date
    ) throws(ValidationError) -> Invocation {
        guard let tool = LookTool(rawValue: name), allowed.contains(tool) else {
            throw .unknownTool(name)
        }
        guard let parsed = JSONValue(data: Data(argumentsJSON.utf8)) else {
            throw .invalidJSON
        }
        return try tool.validate(arguments: parsed, now: now)
    }

    static func validate(
        name: String, arguments: JSONValue,
        allowed: Set<LookTool>, now: Date
    ) throws(ValidationError) -> Invocation {
        guard let tool = LookTool(rawValue: name), allowed.contains(tool) else {
            throw .unknownTool(name)
        }
        return try tool.validate(arguments: arguments, now: now)
    }

    func validate(arguments: JSONValue, now: Date) throws(ValidationError) -> Invocation {
        guard let fields = arguments.objectValue else { throw .expectedObject }
        try rejectUnknownFields(in: fields)

        switch self {
        case .copyText:
            let text = try requiredMultiline("text", in: fields, max: Self.copyTextLimit)
            guard text.unicodeScalars.contains(where: LookTextVisibility.isVisibleBase) else {
                throw .emptyValue(field: "text")
            }
            return .copyText(text: text)

        case .calendarDraftEvent, .calendarCreateEvent:
            let title = try requiredSingleLine("title", in: fields, max: Self.titleLimit)
            let start = try requiredDate("start", in: fields, now: now)
            let duration = try optionalInt(
                "duration_minutes", in: fields, range: Self.durationRange) ?? Self.defaultDurationMinutes
            let location = try optionalSingleLine("location", in: fields, max: Self.locationLimit, allowEmpty: true)
            if self == .calendarCreateEvent {
                try requireShowable("title", title)
                try requireShowable("location", location)
            }
            let notes = self == .calendarDraftEvent
                ? try optionalMultiline("notes", in: fields, max: Self.draftNotesLimit)
                : try confirmedNotes(in: fields)
            if self == .calendarDraftEvent, let notes {
                let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
                    > Self.draftNotesMaxLines
                {
                    throw .valueOutOfRange(field: "notes")
                }
            }
            return self == .calendarDraftEvent
                ? .calendarDraftEvent(
                    title: title, start: start, durationMinutes: duration, location: location, notes: notes)
                : .calendarCreateEvent(
                    title: title, start: start, durationMinutes: duration, location: location, notes: notes)

        case .mailDraft:
            let to = try optionalEmails("to", in: fields)
            let subject = try optionalSingleLine("subject", in: fields, max: Self.subjectLimit, allowEmpty: true)
            let body = try optionalMultiline("body", in: fields, max: Self.bodyLimit)
            guard !to.isEmpty || subject != nil || body != nil else { throw .noChanges }
            guard let url = LookActionURL.mailDraft(to: to, subject: subject, body: body) else {
                throw .invalidEmail(field: "to")
            }
            return .mailDraft(to: to, subject: subject, body: body, url: url)

        case .openURL:
            return .openURL(url: try requiredWebURL("url", in: fields))

        case .mapsDirections:
            let destination = try requiredMultiline("destination", in: fields, max: Self.destinationLimit)
            guard let url = LookActionURL.directions(to: destination) else {
                throw .emptyValue(field: "destination")
            }
            return .mapsDirections(destination: destination, url: url)

        case .reminderCreate:
            let title = try requiredSingleLine("title", in: fields, max: Self.titleLimit)
            try requireShowable("title", title)
            let due = try optionalDate("due", in: fields, now: now)
            let notes = try confirmedNotes(in: fields)
            return .reminderCreate(title: title, due: due, notes: notes)

        case .calendarRead:
            let start = try requiredDate("start", in: fields, now: now)
            let end = try requiredDate("end", in: fields, now: now)
            guard end > start else { throw .invalidRange("end must be after start") }
            guard end.timeIntervalSince(start) <= Self.maxReadSpanSeconds else {
                throw .invalidRange("range exceeds 90 days")
            }
            return .calendarRead(start: start, end: end)

        case .calendarChangeEvent:
            let eventID = try requiredSingleLine("event_id", in: fields, max: Self.eventIDLimit)
            let title = try optionalSingleLine("title", in: fields, max: Self.titleLimit)
            let start = try optionalDate("start", in: fields, now: now)
            let duration = try optionalInt("duration_minutes", in: fields, range: Self.durationRange)
            let location = try optionalSingleLine("location", in: fields, max: Self.locationLimit, allowEmpty: true)
            let notes = try optionalMultiline("notes", in: fields, max: Self.notesLimit)
            guard title != nil || start != nil || duration != nil || location != nil || notes != nil else {
                throw .noChanges
            }
            return .calendarChangeEvent(
                eventID: eventID, title: title, start: start, durationMinutes: duration,
                location: location, notes: notes)

        case .safariReadTab:
            return .safariReadTab

        case .safariOpenTab:
            return .safariOpenTab(url: try requiredWebURL("url", in: fields))

        case .mailReadSelected:
            return .mailReadSelected

        case .mailSend:
            let to = try requiredEmails("to", in: fields)
            let subject = try requiredSingleLine("subject", in: fields, max: Self.subjectLimit)
            let body = try requiredMultiline("body", in: fields, max: Self.bodyLimit)
            return .mailSend(to: to, subject: subject, body: body)
        }
    }

    // MARK: - Schema & field helpers

    private static func objectSchema(properties: [String: JSONValue], required: [String]) -> JSONValue {
        .object([
            "type": .string("object"),
            "additionalProperties": .bool(false),
            "properties": .object(properties),
            "required": .array(required.map(JSONValue.string)),
        ])
    }

    private var allowedFields: Set<String> {
        Set(inputSchema.objectValue?["properties"]?.objectValue?.keys ?? [:].keys)
    }

    private func rejectUnknownFields(in fields: [String: JSONValue]) throws(ValidationError) {
        let allowed = allowedFields
        for key in fields.keys.sorted() where !allowed.contains(key) {
            throw .unknownField(key)
        }
    }

    private func requiredSingleLine(
        _ field: String, in fields: [String: JSONValue], max: Int
    ) throws(ValidationError) -> String {
        guard let raw = fields[field] else { throw .missingField(field) }
        return try validateSingleLine(field, value: raw, max: max)
    }

    private func optionalSingleLine(
        _ field: String, in fields: [String: JSONValue], max: Int, allowEmpty: Bool = false
    ) throws(ValidationError) -> String? {
        guard let raw = fields[field], raw != .null else { return nil }
        let text = try checkSingleLine(field, value: raw, max: max)
        if !text.unicodeScalars.contains(where: LookTextVisibility.isVisibleBase) {
            if allowEmpty { return nil }
            throw .emptyValue(field: field)
        }
        return text
    }

    private func validateSingleLine(
        _ field: String, value: JSONValue, max: Int
    ) throws(ValidationError) -> String {
        let trimmed = try checkSingleLine(field, value: value, max: max)
        guard trimmed.unicodeScalars.contains(where: LookTextVisibility.isVisibleBase) else {
            throw .emptyValue(field: field)
        }
        return trimmed
    }

    private func checkSingleLine(
        _ field: String, value: JSONValue, max: Int
    ) throws(ValidationError) -> String {
        guard let text = value.stringValue else { throw .wrongType(field: field, expected: "string") }
        guard text.unicodeScalars.count <= max else { throw .tooLong(field: field, max: max) }
        guard !text.unicodeScalars.contains(where: Self.isDisallowedSingleLineScalar) else {
            throw .invalidCharacters(field: field)
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// Notes a confirmation shows are saved as shown: trimmed, short enough to fit, nothing invisible.
    private func confirmedNotes(in fields: [String: JSONValue]) throws(ValidationError) -> String? {
        guard let raw = try optionalMultiline("notes", in: fields, max: Self.changeNotesLimit) else {
            return nil
        }
        let notes = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard notes.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
            <= Self.changeNotesMaxLines
        else { throw .valueOutOfRange(field: "notes") }
        try requireShowable("notes", notes)
        return notes
    }

    /// Refuses text a dialog cannot show honestly: invisible characters and runs of blank padding.
    private func requireShowable(_ field: String, _ text: String?) throws(ValidationError) {
        var blanks = 0
        var followsVisible = false
        for scalar in (text ?? "").unicodeScalars {
            if scalar.properties.generalCategory == .format || scalar == "\t" {
                throw .invalidCharacters(field: field)
            }
            // An invisible mark is kept only where it shapes the visible character right before it.
            if scalar.properties.isDefaultIgnorableCodePoint, Self.isMark(scalar) {
                guard followsVisible else { throw .invalidCharacters(field: field) }
                followsVisible = false
                continue
            }
            let isBlank = scalar.properties.isWhitespace
                || (!LookTextVisibility.isVisibleBase(scalar) && !Self.isMark(scalar))
            followsVisible = !isBlank && !Self.isMark(scalar)
            blanks = isBlank && !CharacterSet.newlines.contains(scalar) ? blanks + 1 : 0
            if blanks > 1 { throw .invalidCharacters(field: field) }
        }
    }

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: true
        default: false
        }
    }

    private func requiredMultiline(
        _ field: String, in fields: [String: JSONValue], max: Int
    ) throws(ValidationError) -> String {
        guard let raw = fields[field] else { throw .missingField(field) }
        return try validateMultiline(field, value: raw, max: max)
    }

    private func optionalMultiline(
        _ field: String, in fields: [String: JSONValue], max: Int, allowEmpty: Bool = true
    ) throws(ValidationError) -> String? {
        guard let raw = fields[field], raw != .null else { return nil }
        let text = try checkMultiline(field, value: raw, max: max)
        if !text.unicodeScalars.contains(where: LookTextVisibility.isVisibleBase) {
            if allowEmpty { return nil }
            throw .emptyValue(field: field)
        }
        return text
    }

    private func validateMultiline(
        _ field: String, value: JSONValue, max: Int
    ) throws(ValidationError) -> String {
        let text = try checkMultiline(field, value: value, max: max)
        guard text.unicodeScalars.contains(where: LookTextVisibility.isVisibleBase) else {
            throw .emptyValue(field: field)
        }
        return text
    }

    private func checkMultiline(
        _ field: String, value: JSONValue, max: Int
    ) throws(ValidationError) -> String {
        guard let text = value.stringValue else { throw .wrongType(field: field, expected: "string") }
        guard text.unicodeScalars.count <= max else { throw .tooLong(field: field, max: max) }
        guard !text.unicodeScalars.contains(where: Self.isDisallowedMultilineScalar) else {
            throw .invalidCharacters(field: field)
        }
        return text
    }

    private static func isDisallowedSingleLineScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned:
            true
        default:
            false
        }
    }

    private static func isDisallowedMultilineScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control:
            scalar != "\n" && scalar != "\r" && scalar != "\t"
        case .surrogate, .privateUse, .unassigned:
            true
        case .format:
            isBidiControl(scalar)
        default:
            false
        }
    }

    private static func isBidiControl(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: true
        default: false
        }
    }

    private func optionalInt(
        _ field: String, in fields: [String: JSONValue], range: ClosedRange<Int>
    ) throws(ValidationError) -> Int? {
        guard let raw = fields[field], raw != .null else { return nil }
        guard case .number(let number) = raw, number.isFinite, number.rounded(.towardZero) == number,
            let intValue = Int(exactly: number)
        else { throw .wrongType(field: field, expected: "integer") }
        guard range.contains(intValue) else { throw .valueOutOfRange(field: field) }
        return intValue
    }

    private func requiredWebURL(_ field: String, in fields: [String: JSONValue]) throws(ValidationError) -> URL {
        guard let raw = fields[field] else { throw .missingField(field) }
        guard let text = raw.stringValue else { throw .wrongType(field: field, expected: "string") }
        guard text.unicodeScalars.count <= LookActionURL.webURLLimit else {
            throw .tooLong(field: field, max: LookActionURL.webURLLimit)
        }
        guard let url = LookActionURL.webURL(text) else { throw .invalidURL(field: field) }
        return url
    }

    private func requiredEmails(_ field: String, in fields: [String: JSONValue]) throws(ValidationError) -> [String] {
        guard let raw = fields[field] else { throw .missingField(field) }
        let list = try parseEmails(field, value: raw)
        guard !list.isEmpty else { throw .emptyValue(field: field) }
        return list
    }

    private func optionalEmails(_ field: String, in fields: [String: JSONValue]) throws(ValidationError) -> [String] {
        guard let raw = fields[field], raw != .null else { return [] }
        return try parseEmails(field, value: raw)
    }

    private func parseEmails(_ field: String, value: JSONValue) throws(ValidationError) -> [String] {
        guard let items = value.arrayValue else { throw .wrongType(field: field, expected: "array of strings") }
        guard items.count <= Self.maxRecipients else { throw .tooManyItems(field: field, max: Self.maxRecipients) }
        var emails: [String] = []
        for item in items {
            guard let text = item.stringValue else {
                throw .wrongType(field: field, expected: "array of strings")
            }
            guard LookActionURL.isValidEmail(text) else { throw .invalidEmail(field: field) }
            emails.append(text)
        }
        return emails
    }

    private func requiredDate(
        _ field: String, in fields: [String: JSONValue], now: Date
    ) throws(ValidationError) -> Date {
        guard let raw = fields[field] else { throw .missingField(field) }
        return try parseDate(field, value: raw, now: now)
    }

    private func optionalDate(
        _ field: String, in fields: [String: JSONValue], now: Date
    ) throws(ValidationError) -> Date? {
        guard let raw = fields[field], raw != .null else { return nil }
        return try parseDate(field, value: raw, now: now)
    }

    private func parseDate(_ field: String, value: JSONValue, now: Date) throws(ValidationError) -> Date {
        guard let text = value.stringValue else { throw .wrongType(field: field, expected: "string") }
        guard let date = Self.parseStrictISO8601(text) else { throw .invalidDate(field: field) }
        let earliest = now.addingTimeInterval(-Self.maxPastDateSeconds)
        let latest = now.addingTimeInterval(Self.maxFutureDateSeconds)
        guard date >= earliest, date <= latest else { throw .dateOutOfRange(field: field) }
        return date
    }

    /// Parses strict RFC 3339 timestamps (full string consumed, no calendar rollover, real offsets).
    private static func parseStrictISO8601(_ text: String) -> Date? {
        let bytes = Array(text.utf8)
        guard bytes.count >= 20, bytes.count <= 35,
            bytes[4] == 45, bytes[7] == 45, bytes[10] == 84,
            bytes[13] == 58, bytes[16] == 58,
            let year = asciiInt(bytes, 0..<4),
            let month = asciiInt(bytes, 5..<7),
            let day = asciiInt(bytes, 8..<10),
            let hour = asciiInt(bytes, 11..<13),
            let minute = asciiInt(bytes, 14..<16),
            let second = asciiInt(bytes, 17..<19),
            (1...12).contains(month),
            (1...daysInMonth(year: year, month: month)).contains(day),
            (0...23).contains(hour),
            (0...59).contains(minute),
            (0...59).contains(second)
        else { return nil }

        var index = 19
        var nanoseconds = 0
        if index < bytes.count, bytes[index] == 46 {
            index += 1
            let fracStart = index
            while index < bytes.count, (48...57).contains(bytes[index]) { index += 1 }
            let fracCount = index - fracStart
            guard (1...9).contains(fracCount), let frac = asciiInt(bytes, fracStart..<index) else {
                return nil
            }
            var scale = 1
            for _ in fracCount..<9 { scale *= 10 }
            nanoseconds = frac * scale
        }

        let offsetSeconds: Int
        let remaining = bytes.count - index
        if remaining == 1, bytes[index] == 90 || bytes[index] == 122 {
            offsetSeconds = 0
        } else if remaining == 6,
            bytes[index] == 43 || bytes[index] == 45,
            bytes[index + 3] == 58,
            let offsetHours = asciiInt(bytes, (index + 1)..<(index + 3)),
            let offsetMinutes = asciiInt(bytes, (index + 4)..<(index + 6)),
            (0...14).contains(offsetHours), (0...59).contains(offsetMinutes)
        {
            let magnitude = offsetHours * 3_600 + offsetMinutes * 60
            let signed = bytes[index] == 43 ? magnitude : -magnitude
            guard (-12 * 3_600...14 * 3_600).contains(signed) else { return nil }
            offsetSeconds = signed
        } else {
            return nil
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let components = DateComponents(
            year: year, month: month, day: day,
            hour: hour, minute: minute, second: second, nanosecond: nanoseconds)
        guard let utcDate = calendar.date(from: components) else { return nil }
        return utcDate.addingTimeInterval(TimeInterval(-offsetSeconds))
    }

    private static func asciiInt(_ bytes: [UInt8], _ range: Range<Int>) -> Int? {
        var value = 0
        for byte in bytes[range] {
            guard (48...57).contains(byte) else { return nil }
            value = value * 10 + Int(byte - 48)
        }
        return value
    }

    private static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: 31
        case 4, 6, 9, 11: 30
        case 2: (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        default: 0
        }
    }
}

enum LookTextVisibility {
    static func isVisibleBase(_ scalar: Unicode.Scalar) -> Bool {
        guard !scalar.properties.isWhitespace, !scalar.properties.isDefaultIgnorableCodePoint else { return false }
        switch scalar.value {
        case 0x2800, 0xFFFC, 0x1D159: return false
        default: break
        }
        return switch scalar.properties.generalCategory {
        case .control, .format, .surrogate, .privateUse, .unassigned, .lineSeparator, .paragraphSeparator,
            .nonspacingMark, .spacingMark, .enclosingMark: false
        default: true
        }
    }
}
