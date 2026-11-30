import Foundation

/// What the Create Event prompt collects, before anything touches the calendar.
struct EventDraft: Sendable, Equatable {
    var title: String = ""
    var startOffsetMinutes: Int = 0
    var durationMinutes: Int = 30
    var fixedStart: Date?
    var location: String?
    var notes: String?

    static let startOffsets = [0, 15, 30, 60]
    static let durations = [15, 30, 45, 60]

    /// A blank title is the one thing that cannot be written; everything else has a default.
    var isValid: Bool { !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var trimmedLocation: String? {
        guard let text = location?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return text
    }

    var trimmedNotes: String? {
        guard let text = notes?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return text
    }

    func start(from now: Date) -> Date {
        fixedStart ?? now.addingTimeInterval(TimeInterval(startOffsetMinutes * 60))
    }

    func end(from now: Date) -> Date {
        start(from: now).addingTimeInterval(TimeInterval(durationMinutes * 60))
    }

    static func durationOptions(including minutes: Int) -> [Int] {
        durations.contains(minutes) ? durations : (durations + [minutes]).sorted()
    }

    static func label(fixedStart date: Date, locale: Locale, timeZone: TimeZone = .current) -> String {
        date.formatted(
            Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, timeZone: timeZone))
    }

    static func label(startOffset minutes: Int, locale: Locale) -> String {
        minutes == 0 ? String(localized: "Now", locale: locale) : label(duration: minutes, locale: locale)
    }

    static func label(duration minutes: Int, locale: Locale) -> String {
        Duration.seconds(minutes * 60).formatted(
            .units(allowed: [.hours, .minutes], width: .abbreviated).locale(locale))
    }
}
