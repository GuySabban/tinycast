import Foundation

/// What a tier B confirmation shows: the tool and every validated argument, never the model's wording.
struct LookConfirmation: Equatable, Sendable {
    struct Field: Equatable, Sendable {
        let label: String
        let value: String
    }

    let tool: LookTool
    let title: String
    let confirmTitle: String
    let symbol: String
    let fields: [Field]

    init?(
        _ invocation: LookTool.Invocation, locale: Locale = .current, timeZone: TimeZone = .current
    ) {
        func date(_ date: Date) -> String {
            var style = Date.FormatStyle(locale: locale, timeZone: timeZone)
                .weekday(.wide).day().month(.wide).year().hour().minute().timeZone(.specificName(.short))
            style.calendar.timeZone = timeZone
            return date.formatted(style)
        }
        let none = String(localized: "None")
        /// The calendar saves optional text trimmed, so the dialog shows it trimmed too.
        func saved(_ text: String?) -> String? {
            let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed?.isEmpty == false ? trimmed : nil
        }
        switch invocation {
        case .reminderCreate(let title, let due, let notes):
            tool = .reminderCreate
            self.title = String(localized: "Create this reminder?")
            confirmTitle = String(localized: "Create Reminder")
            symbol = "checklist"
            fields = [
                Field(label: String(localized: "Title"), value: title),
                Field(label: String(localized: "Due"), value: due.map(date) ?? none),
                Field(label: String(localized: "Notes"), value: notes ?? none),
            ]
        case .calendarCreateEvent(let title, let start, let durationMinutes, let location, let notes):
            tool = .calendarCreateEvent
            self.title = String(localized: "Save this event to your calendar?")
            confirmTitle = String(localized: "Save Event")
            symbol = "calendar.badge.plus"
            let length = Duration.seconds(durationMinutes * 60)
                .formatted(.units(allowed: [.hours, .minutes], width: .wide).locale(locale))
            fields = [
                Field(label: String(localized: "Title"), value: title),
                Field(label: String(localized: "Starts"), value: date(start)),
                Field(
                    label: String(localized: "Ends"),
                    value: date(start.addingTimeInterval(TimeInterval(durationMinutes * 60)))),
                Field(label: String(localized: "Duration"), value: length),
                Field(label: String(localized: "Location"), value: saved(location) ?? none),
                Field(label: String(localized: "Notes"), value: saved(notes) ?? none),
            ]
        default:
            return nil
        }
    }

    /// Continuation lines are indented so text inside a value cannot pose as another field.
    var message: String {
        let header = String(localized: "Look's AI asked for this. Nothing happens unless you confirm.")
        let toolLine = String(localized: "Tool") + ": " + tool.rawValue
        let lines = fields.map { field in
            let parts = field.value.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            guard parts.count > 1 else { return "\(field.label): \(field.value)" }
            return "\(field.label):\n" + parts.map { "    " + $0 }.joined(separator: "\n")
        }
        return ([header, "", toolLine] + lines).joined(separator: "\n")
    }
}
