import EventKit

/// Writes the one reminder a confirmed `reminder_create` call names; it never reads reminders back.
@MainActor
final class LookReminderWriter {
    private var store: EKEventStore?

    /// macOS has no write-only grant for Reminders, so the first use asks for full access.
    func requestAccess() async -> Bool {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: return true
        case .notDetermined: return await Self.askForAccess()
        default: return false
        }
    }

    nonisolated private static func askForAccess() async -> Bool {
        (try? await EKEventStore().requestFullAccessToReminders()) ?? false
    }

    func create(title: String, due: Date?, notes: String?) -> Bool {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return false }
        let store = store ?? EKEventStore()
        self.store = store
        guard let list = store.defaultCalendarForNewReminders() else { return false }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = list
        reminder.title = title
        reminder.notes = notes
        if let due {
            reminder.dueDateComponents = Calendar.current.dateComponents(
                [.calendar, .timeZone, .year, .month, .day, .hour, .minute], from: due)
            reminder.addAlarm(EKAlarm(absoluteDate: due))
        }
        return (try? store.save(reminder, commit: true)) != nil
    }
}
