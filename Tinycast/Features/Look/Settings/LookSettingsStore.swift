import Foundation

/// Look's enablement and one-time notice under raw keys, outside backups and `settings.json` (D6, D37).
@MainActor
@Observable
final class LookSettingsStore {
    private static let enabledKey = "lookEnabled"
    private static let noticeAcceptedKey = "lookNoticeAccepted"

    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Self.enabledKey) }
    }

    var hasAcceptedNotice: Bool {
        didSet { defaults.set(hasAcceptedNotice, forKey: Self.noticeAcceptedKey) }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? false
        hasAcceptedNotice = defaults.object(forKey: Self.noticeAcceptedKey) as? Bool ?? false
    }

    @discardableResult
    func reload() -> Bool {
        let enabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? false
        let accepted = defaults.object(forKey: Self.noticeAcceptedKey) as? Bool ?? false
        let changed = isEnabled != enabled || hasAcceptedNotice != accepted
        if isEnabled != enabled { isEnabled = enabled }
        if hasAcceptedNotice != accepted { hasAcceptedNotice = accepted }
        return changed
    }
}
