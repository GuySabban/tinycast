import AppKit

@MainActor
final class AppSettings {
    var clipboardDisabledApps: Set<String> = []
}

enum Permissions {
    static func isAccessibilityTrusted() -> Bool { false }
    static func ensureAccessibility() -> Bool { false }
    static func canControl(_ app: NSRunningApplication, prompt: Bool) -> Bool { false }
}

extension LauncherWidget {
    var symbol: String { "" }
}

@MainActor private var failures = 0

@MainActor
private func check(_ condition: Bool, _ label: String, file: StaticString = #file, line: UInt = #line) {
    if condition { return }
    fputs("FAIL (\(file):\(line)): \(label)\n", stderr)
    failures += 1
}

private func testContext() -> LookPrompt.Context {
    LookPrompt.Context(
        appName: "Test", bundleID: "com.example.test", windowTitle: "Window",
        date: Date(), timeZone: .gmt, language: "en", tools: [.copyText])
}

@MainActor
private final class FakeTurnSession: LookTurnSession {
    var suggestHandler: @MainActor () async throws -> [LookSuggestion] = { [] }
    var actHandler: @MainActor (LookPrompt.ChosenAction) async throws -> LookTurns.ActResult = { _ in
        LookTurns.ActResult(reply: "Done", receipts: [])
    }
    var suggestCalls = 0
    var actCalls: [LookPrompt.ChosenAction] = []
    var onDeinit: (@Sendable () -> Void)?

    func suggest() async throws -> [LookSuggestion] {
        suggestCalls += 1
        return try await suggestHandler()
    }

    func act(_ action: LookPrompt.ChosenAction) async throws -> LookTurns.ActResult {
        actCalls.append(action)
        return try await actHandler(action)
    }

    deinit {
        onDeinit?()
    }
}

private func makeDefaults() -> UserDefaults {
    let suite = "com.tinycast.test.look.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return defaults
}

@MainActor
private func waitUntil(
    timeout: Duration = .seconds(2),
    _ condition: @MainActor () -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while !condition() {
        if ContinuousClock.now >= deadline { return false }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}

@MainActor
private func runAll() async {
    // 1. Settings store defaults to off and notice unaccepted, persists and reloads.
    do {
        let defaults = makeDefaults()
        let store = LookSettingsStore(defaults: defaults)
        check(!store.isEnabled, "Look defaults to disabled")
        check(!store.hasAcceptedNotice, "Notice defaults to unaccepted")
        store.isEnabled = true
        store.hasAcceptedNotice = true
        let mirror = LookSettingsStore(defaults: defaults)
        check(mirror.isEnabled, "Persists isEnabled")
        check(mirror.hasAcceptedNotice, "Persists hasAcceptedNotice")
        defaults.set(false, forKey: "lookEnabled")
        check(mirror.reload(), "reload reports change")
        check(!mirror.isEnabled, "reload reads updated isEnabled")
        check(!mirror.reload(), "second reload reports no change")
    }

    // 2. Codex readiness resolution.
    do {
        let models: [LookCodexReadiness.Snapshot.Model] = [
            .init(id: "gpt-5.3-codex", isDefault: true),
            .init(id: "gpt-5.4", isDefault: false),
        ]
        check(
            LookCodexReadiness.resolve(.init(
                aiEnabled: false, codexEnabled: true, connection: .connected,
                models: models, preferredModelID: nil)) == .aiDisabled,
            "AI disabled wins")
        check(
            LookCodexReadiness.resolve(.init(
                aiEnabled: true, codexEnabled: false, connection: .connected,
                models: models, preferredModelID: nil)) == .codexDisabled,
            "Codex disabled wins")
        check(
            LookCodexReadiness.resolve(.init(
                aiEnabled: true, codexEnabled: true, connection: .signedOut,
                models: models, preferredModelID: nil)) == .signedOut,
            "Signed out reported")
        check(
            LookCodexReadiness.resolve(.init(
                aiEnabled: true, codexEnabled: true, connection: .notInstalled,
                models: models, preferredModelID: nil)) == .notInstalled,
            "Not installed reported")
        check(
            LookCodexReadiness.resolve(.init(
                aiEnabled: true, codexEnabled: true, connection: .connected,
                isChatGPTAccount: false, models: models, preferredModelID: "gpt-5.4")) == .signedOut,
            "API-key or custom-provider Codex sign-in rejected before capture")
        check(
            LookCodexReadiness.resolve(.init(
                aiEnabled: true, codexEnabled: true, connection: .connected,
                models: models, preferredModelID: "gpt-5.4")) == .ready(model: "gpt-5.4"),
            "Preferred Codex model chosen when present")
        check(
            LookCodexReadiness.resolve(.init(
                aiEnabled: true, codexEnabled: true, connection: .connected,
                models: models, preferredModelID: "missing")) == .ready(model: "gpt-5.3-codex"),
            "Default Codex model chosen when preferred absent")
    }

    // 3. Row projection for query vs suggestions.
    do {
        let s1 = LookSuggestion(title: "Copy error", symbol: "doc.on.doc", detail: "Copies the trace")
        let loadingRows = LookRow.rows(for: .ready(suggestions: .loading, act: .idle), query: "")
        check(loadingRows == [.loadingSuggestions], "Empty query while loading shows loading row")
        check(!loadingRows[0].isActivatable, "Loading row is not activatable")

        let customWhileLoading = LookRow.rows(
            for: .ready(suggestions: .loading, act: .idle), query: "  Summarize error  ")
        check(customWhileLoading == [.customAction("Summarize error")], "Typed custom action immediately activatable")
        check(customWhileLoading[0].isActivatable, "Custom action is activatable")

        let loadedWithQuery = LookRow.rows(
            for: .ready(suggestions: .loaded([s1]), act: .idle), query: "Explain")
        check(loadedWithQuery == [.customAction("Explain"), .suggestion(0, s1)], "Custom action leads suggestions")

        let actingRows = LookRow.rows(
            for: .ready(suggestions: .loaded([s1]), act: .running(actionTitle: "Explain")), query: "Explain")
        check(actingRows.isEmpty, "Acting hides selectable rows")
    }

    // 4. Disabled coordinator does nothing.
    do {
        let defaults = makeDefaults()
        let settings = LookSettingsStore(defaults: defaults)
        var noticeAsked = false
        var captured = false
        var opened = false
        let coordinator = LookCoordinator(
            settings: settings,
            resolveCodex: { .ready(model: "gpt-5.3-codex") },
            isScreenRecordingGranted: { true },
            confirmNotice: { noticeAsked = true; return true },
            captureAndEncode: { captured = true; return AIImage(data: Data([1]), mimeType: "image/png") },
            readContext: { testContext() },
            openLookScreen: { opened = true },
            openAISettings: {})
        coordinator.start()
        check(coordinator.phase == .idle && !noticeAsked && !captured && !opened, "Disabled Look is inert")
    }

    // 5. Codex not ready shows noCodex row without asking notice or capturing.
    do {
        let defaults = makeDefaults()
        let settings = LookSettingsStore(defaults: defaults)
        settings.isEnabled = true
        var noticeAsked = false
        var captured = false
        var aiSettingsOpened = false
        let coordinator = LookCoordinator(
            settings: settings,
            resolveCodex: { .signedOut },
            isScreenRecordingGranted: { true },
            confirmNotice: { noticeAsked = true; return true },
            captureAndEncode: { captured = true; return AIImage(data: Data([1]), mimeType: "image/png") },
            readContext: { testContext() },
            openLookScreen: {},
            openAISettings: { aiSettingsOpened = true })
        coordinator.start()
        check(coordinator.phase == .noCodex(.signedOut), "Shows noCodex(.signedOut)")
        check(!noticeAsked && !captured, "No notice or capture when Codex signed out")
        let rows = LookRow.rows(for: coordinator.phase, query: "")
        check(rows == [.openAISettings(.signedOut)], "Single noCodex row")
        coordinator.activate(rows[0])
        check(aiSettingsOpened, "Activating noCodex row opens AI settings")
    }

    // 6. Missing Screen Recording requests once and shows permission + relaunch rows.
    do {
        let defaults = makeDefaults()
        let settings = LookSettingsStore(defaults: defaults)
        settings.isEnabled = true
        var requestCount = 0
        var settingsOpened = 0
        var relaunched = 0
        let coordinator = LookCoordinator(
            settings: settings,
            resolveCodex: { .ready(model: "gpt-5.3-codex") },
            isScreenRecordingGranted: { false },
            requestScreenRecording: { requestCount += 1 },
            openScreenRecordingSettings: { settingsOpened += 1 },
            confirmNotice: { true },
            captureAndEncode: { AIImage(data: Data([1]), mimeType: "image/png") },
            readContext: { testContext() },
            openLookScreen: {},
            openAISettings: {},
            relaunchApp: { relaunched += 1 })
        coordinator.start()
        coordinator.start()
        check(coordinator.phase == .needsPermission, "Shows needsPermission")
        check(requestCount == 1, "Requests Screen Recording only once per session")
        let rows = LookRow.rows(for: coordinator.phase, query: "")
        check(rows == [.openScreenRecordingSettings, .relaunchApp], "Shows Settings + Relaunch rows")
        coordinator.activate(rows[0])
        coordinator.activate(rows[1])
        check(settingsOpened == 1 && relaunched == 1, "Permission rows dispatch actions")
    }

    // 7. Declining D37 one-time notice captures nothing and leaves notice unaccepted.
    do {
        let defaults = makeDefaults()
        let settings = LookSettingsStore(defaults: defaults)
        settings.isEnabled = true
        var captured = false
        var noticeAsked = false
        let coordinator = LookCoordinator(
            settings: settings,
            resolveCodex: { .ready(model: "gpt-5.3-codex") },
            isScreenRecordingGranted: { true },
            confirmNotice: { noticeAsked = true; return false },
            captureAndEncode: { captured = true; return AIImage(data: Data([1]), mimeType: "image/png") },
            readContext: { testContext() },
            openLookScreen: {},
            openAISettings: {})
        coordinator.start()
        _ = await waitUntil { noticeAsked }
        try? await Task.sleep(for: .milliseconds(30))
        check(!settings.hasAcceptedNotice, "Declined notice stays unaccepted")
        check(!captured, "Declined notice never captures")
        check(coordinator.phase == .idle, "Declined notice returns to idle")
    }

    // 8. Accepting notice runs capture -> suggest -> act -> ActFailure receipt unwrapping -> hide drops session.
    do {
        let defaults = makeDefaults()
        let settings = LookSettingsStore(defaults: defaults)
        settings.isEnabled = true
        let s1 = LookSuggestion(title: "Copy code", symbol: "doc.on.doc", detail: "Copies the snippet")
        let fake = FakeTurnSession()
        fake.suggestHandler = { [s1] }
        fake.actHandler = { _ in
            throw LookTurns.ActFailure(
                underlying: LookTurns.Failure.timedOut,
                receipts: [
                    LookToolReceipt(id: 0, kind: .copyText(text: "let x = 42"), outcome: .succeeded),
                    LookToolReceipt(id: 1, kind: .copyText(text: "secret"), outcome: .failed),
                ])
        }
        var noticeCount = 0
        var openedCount = 0
        let coordinator = LookCoordinator(
            settings: settings,
            resolveCodex: { .ready(model: "gpt-5.3-codex") },
            isScreenRecordingGranted: { true },
            confirmNotice: { noticeCount += 1; return true },
            captureAndEncode: { AIImage(data: Data([1, 2, 3]), mimeType: "image/png") },
            readContext: { testContext() },
            makeTurns: { _, _, _, _ in fake },
            openLookScreen: { openedCount += 1 },
            openAISettings: {})
        coordinator.start()
        let loaded = await waitUntil {
            coordinator.phase == .ready(suggestions: .loaded([s1]), act: .idle)
        }
        check(loaded, "Suggestions loaded after accepting notice")
        check(settings.hasAcceptedNotice, "Notice acceptance persisted")
        check(noticeCount == 1 && openedCount == 1, "Notice asked once and screen opened")

        var cleared = false
        coordinator.activate(.suggestion(0, s1)) { cleared = true }
        check(cleared, "Activating suggestion clears query")
        let failedWithReceipts = await waitUntil {
            if case .ready(_, .failed(_, .timedOut, let receipts)) = coordinator.phase {
                return receipts.count == 2
                    && receipts[0].kind == .copyText(text: "let x = 42") && receipts[0].outcome == .succeeded
                    && receipts[1].kind == .copyText(text: "secret") && receipts[1].outcome == .failed
            }
            return false
        }
        check(failedWithReceipts, "ActFailure unwrapped with copy receipts preserved on timeout")

        coordinator.paletteDidHide()
        check(coordinator.phase == .idle, "paletteDidHide resets phase to idle")
    }

    // 9. Escape during act cancels the running act turn and preserves ActFailure cancellation receipts.
    do {
        let defaults = makeDefaults()
        let settings = LookSettingsStore(defaults: defaults)
        settings.isEnabled = true
        settings.hasAcceptedNotice = true
        let fake = FakeTurnSession()
        fake.suggestHandler = { [] }
        fake.actHandler = { _ in
            do {
                try await Task.sleep(for: .seconds(5))
                return LookTurns.ActResult(reply: "Late", receipts: [])
            } catch {
                throw LookTurns.ActFailure(
                    underlying: error,
                    receipts: [
                        LookToolReceipt(id: 0, kind: .copyText(text: "before cancel"), outcome: .succeeded),
                        LookToolReceipt(
                            id: 1,
                            kind: .mailDraft(
                                to: ["dana@example.com"], subject: "Unsent",
                                url: URL(string: "mailto:dana@example.com")!),
                            outcome: .succeeded),
                    ])
            }
        }
        let coordinator = LookCoordinator(
            settings: settings,
            resolveCodex: { .ready(model: "gpt-5.3-codex") },
            isScreenRecordingGranted: { true },
            confirmNotice: { false },
            captureAndEncode: { AIImage(data: Data([1]), mimeType: "image/png") },
            readContext: { testContext() },
            makeTurns: { _, _, _, _ in fake },
            openLookScreen: {},
            openAISettings: {})
        coordinator.start()
        _ = await waitUntil {
            if case .ready = coordinator.phase { return true }
            return false
        }
        coordinator.activate(.customAction("Copy address"))
        _ = await waitUntil { coordinator.isActing }
        check(coordinator.cancelRunningAct(), "cancelRunningAct returns true while acting")
        let cancelled = await waitUntil {
            if case .ready(_, .cancelled(let title, let receipts)) = coordinator.phase {
                return title == "Copy address" && receipts.count == 2
                    && receipts[0].kind == .copyText(text: "before cancel")
                    && receipts[0].outcome == .succeeded
                    && receipts[1].tool == .mailDraft
                    && receipts[1].outcome == .notOpened
            }
            return false
        }
        check(cancelled, "Cancelled act preserves prior copy receipts and marks unlaunched hand-overs notOpened")
        check(!coordinator.cancelRunningAct(), "cancelRunningAct returns false once stopped")
    }

    // 10. Every way of leaving Look on PaletteState cancels in-flight work, drops the session,
    // and never leaves a dead Look frame on the back stack.
    do {
        enum ExitPath: String, CaseIterable {
            case pop, pushOther, prepareLauncher, tabToLauncher, pushCarryingQuery
        }
        for path in ExitPath.allCases {
            let defaults = makeDefaults()
            let settings = LookSettingsStore(defaults: defaults)
            settings.isEnabled = true
            settings.hasAcceptedNotice = true
            let palette = PaletteState()
            var actCancelled = false
            weak var weakSession: FakeTurnSession?
            let coordinator = LookCoordinator(
                settings: settings,
                resolveCodex: { .ready(model: "gpt-5.3-codex") },
                isScreenRecordingGranted: { true },
                confirmNotice: { false },
                captureAndEncode: { AIImage(data: Data([1]), mimeType: "image/png") },
                readContext: { testContext() },
                makeTurns: { _, _, _, _ in
                    let fake = FakeTurnSession()
                    fake.suggestHandler = { [] }
                    fake.actHandler = { _ in
                        do {
                            try await Task.sleep(for: .seconds(5))
                            return LookTurns.ActResult(reply: "Late", receipts: [])
                        } catch {
                            actCancelled = true
                            throw error
                        }
                    }
                    weakSession = fake
                    return fake
                },
                openLookScreen: {
                    if path == .pop {
                        palette.prepare(mode: .launcher)
                        palette.push(mode: .look)
                    } else {
                        palette.prepare(mode: .look)
                    }
                },
                openAISettings: {})
            coordinator.bind(to: palette)
            coordinator.start()
            _ = await waitUntil {
                if case .ready = coordinator.phase { return true }
                return false
            }
            coordinator.activate(.customAction("Run"))
            _ = await waitUntil { coordinator.isActing }
            check(weakSession != nil, "\(path.rawValue): session alive while acting")

            switch path {
            case .pop: _ = palette.pop()
            case .pushOther: palette.push(mode: .clipboard)
            case .prepareLauncher: palette.prepare(mode: .launcher)
            case .tabToLauncher: palette.mode = .launcher
            case .pushCarryingQuery: palette.pushCarryingQuery(mode: .clipboard)
            }

            check(coordinator.phase == .idle, "\(path.rawValue): phase reset to idle synchronously")
            check(
                !palette.backStack.contains { $0.mode == .look },
                "\(path.rawValue): Look never saved on backStack")
            let stopped = await waitUntil { actCancelled && weakSession == nil }
            check(stopped, "\(path.rawValue): in-flight act cancelled and session dropped")
        }
    }

    // 11. Deep-link consent policy requires consent every time for Look (no standing approval),
    // while other commands keep their standing-approval behaviour.
    check(
        DeepLinkConsentPolicy.requiresConsent(.command(.look)),
        "Deep-link consent required for CommandID.look")
    check(
        !DeepLinkConsentPolicy.allowsStandingApproval(.command(.look)),
        "Look deep link never offers Always Allow")
    check(
        DeepLinkConsentPolicy.needsPrompt(
            .command(.look), input: .none, key: "command:look", allowedKeys: ["command:look"]),
        "Previously stored standing approval is ignored for Look")
    check(
        DeepLinkConsentPolicy.allowsStandingApproval(.command(.quit)),
        "Other deep links still allow standing approval")
    check(
        !DeepLinkConsentPolicy.needsPrompt(
            .command(.quit), input: .none, key: "command:quit", allowedKeys: ["command:quit"]),
        "Other deep links still honour stored standing approval")

    // 12. Tier A hand-over tools: calendar_draft_event opens editor; mail_draft closes Look;
    // declined open_url keeps Look open showing the receipt.
    do {
        let fixedStart = Date(timeIntervalSince1970: 1_796_120_400)
        var drafted: EventDraft?
        let defaults = makeDefaults()
        let settings = LookSettingsStore(defaults: defaults)
        settings.isEnabled = true
        settings.hasAcceptedNotice = true
        let fake = FakeTurnSession()
        fake.suggestHandler = { [] }
        fake.actHandler = { _ in
            LookTurns.ActResult(
                reply: "Opened the event editor.",
                receipts: [
                    LookToolReceipt(
                        id: 0,
                        kind: .calendarDraftEvent(
                            title: "Design Review", start: fixedStart, durationMinutes: 45,
                            location: "Room 2", notes: "Agenda"),
                        outcome: .succeeded)
                ])
        }
        let coordinator = LookCoordinator(
            settings: settings,
            resolveCodex: { .ready(model: "gpt-5.3-codex") },
            isScreenRecordingGranted: { true },
            confirmNotice: { true },
            captureAndEncode: { AIImage(data: Data([1]), mimeType: "image/png") },
            readContext: { testContext() },
            makeTurns: { _, _, _, _ in fake },
            openLookScreen: {},
            openCalendarDraft: { draft in drafted = draft; return true },
            openAISettings: {})
        coordinator.start()
        _ = await waitUntil { if case .ready = coordinator.phase { true } else { false } }
        coordinator.activate(.customAction("Add event"))
        let handedOver = await waitUntil { drafted != nil }
        check(
            handedOver && drafted == EventDraft(
                title: "Design Review", durationMinutes: 45, fixedStart: fixedStart,
                location: "Room 2", notes: "Agenda"),
            "calendar_draft_event hands over exact EventDraft with fixedStart")
    }

    do {
        var closedCount = 0
        var mailURLs: [URL] = []
        let mailURL = URL(string: "mailto:dana@example.com?subject=Reply")!
        let defaults = makeDefaults()
        let settings = LookSettingsStore(defaults: defaults)
        settings.isEnabled = true
        settings.hasAcceptedNotice = true
        let fake = FakeTurnSession()
        fake.suggestHandler = { [] }
        fake.actHandler = { _ in
            LookTurns.ActResult(
                reply: "Drafted.",
                receipts: [
                    LookToolReceipt(
                        id: 0,
                        kind: .mailDraft(to: ["dana@example.com"], subject: "Reply", url: mailURL),
                        outcome: .succeeded)
                ])
        }
        let coordinator = LookCoordinator(
            settings: settings,
            resolveCodex: { .ready(model: "gpt-5.3-codex") },
            isScreenRecordingGranted: { true },
            confirmNotice: { true },
            captureAndEncode: { AIImage(data: Data([1]), mimeType: "image/png") },
            readContext: { testContext() },
            makeTurns: { _, _, _, _ in fake },
            openLookScreen: {},
            closeLookScreen: { closedCount += 1 },
            openMailDraft: { mailURLs.append($0); return true },
            openAISettings: {})
        coordinator.start()
        _ = await waitUntil { if case .ready = coordinator.phase { true } else { false } }
        coordinator.activate(.customAction("Draft mail"))
        let closed = await waitUntil { closedCount == 1 && coordinator.phase == .idle }
        check(closed && mailURLs == [mailURL], "mail_draft opens mailto URL after turn completes and closes Look")
    }

    do {
        var closedCount = 0
        let defaults = makeDefaults()
        let settings = LookSettingsStore(defaults: defaults)
        settings.isEnabled = true
        settings.hasAcceptedNotice = true
        let fake = FakeTurnSession()
        fake.suggestHandler = { [] }
        fake.actHandler = { _ in
            LookTurns.ActResult(
                reply: "Opening.",
                receipts: [
                    LookToolReceipt(
                        id: 0,
                        kind: .mapsDirections(destination: "12 Herzl St", url: URL(string: "maps://?daddr=12%20Herzl%20St")!),
                        outcome: .succeeded)
                ])
        }
        let coordinator = LookCoordinator(
            settings: settings,
            resolveCodex: { .ready(model: "gpt-5.3-codex") },
            isScreenRecordingGranted: { true },
            confirmNotice: { true },
            captureAndEncode: { AIImage(data: Data([1]), mimeType: "image/png") },
            readContext: { testContext() },
            makeTurns: { _, _, _, _ in fake },
            openLookScreen: {},
            closeLookScreen: { closedCount += 1 },
            openMapsDirections: { _ in false },
            openAISettings: {})
        coordinator.start()
        _ = await waitUntil { if case .ready = coordinator.phase { true } else { false } }
        coordinator.activate(.customAction("Directions"))
        let stayedFailed = await waitUntil {
            if case .ready(_, .completed(_, _, let receipts)) = coordinator.phase {
                return receipts.count == 1 && receipts[0].outcome == .failed
            }
            return false
        }
        check(stayedFailed && closedCount == 0, "Failed post-turn hand-over keeps Look open with failed receipt")
    }

    do {
        var closedCount = 0
        let defaults = makeDefaults()
        let settings = LookSettingsStore(defaults: defaults)
        settings.isEnabled = true
        settings.hasAcceptedNotice = true
        let fake = FakeTurnSession()
        fake.suggestHandler = { [] }
        fake.actHandler = { _ in
            LookTurns.ActResult(
                reply: "Cancelled.",
                receipts: [
                    LookToolReceipt(
                        id: 0,
                        kind: .openURL(url: URL(string: "https://example.com")!),
                        outcome: .declined)
                ])
        }
        let coordinator = LookCoordinator(
            settings: settings,
            resolveCodex: { .ready(model: "gpt-5.3-codex") },
            isScreenRecordingGranted: { true },
            confirmNotice: { true },
            captureAndEncode: { AIImage(data: Data([1]), mimeType: "image/png") },
            readContext: { testContext() },
            makeTurns: { _, _, _, _ in fake },
            openLookScreen: {},
            closeLookScreen: { closedCount += 1 },
            openAISettings: {})
        coordinator.start()
        _ = await waitUntil { if case .ready = coordinator.phase { true } else { false } }
        coordinator.activate(.customAction("Open link"))
        let stayedOpen = await waitUntil {
            if case .ready(_, .completed(_, _, let receipts)) = coordinator.phase {
                return receipts.count == 1 && receipts[0].outcome == .declined
            }
            return false
        }
        check(stayedOpen && closedCount == 0, "Declined open_url keeps Look open with declined receipt")
    }

    // 18. Timeout after an approved open_url reports .notOpened instead of silently dropping the link.
    do {
        let defaults = makeDefaults()
        let settings = LookSettingsStore(defaults: defaults)
        var openedURLs: [URL] = []
        var closedCount = 0
        settings.isEnabled = true
        settings.hasAcceptedNotice = true
        let fake = FakeTurnSession()
        fake.suggestHandler = { [] }
        fake.actHandler = { _ in
            throw LookTurns.ActFailure(
                underlying: LookTurns.Failure.timedOut,
                receipts: [
                    LookToolReceipt(
                        id: 0,
                        kind: .openURL(url: URL(string: "https://example.com/slow")!),
                        outcome: .succeeded)
                ])
        }
        let coordinator = LookCoordinator(
            settings: settings,
            resolveCodex: { .ready(model: "gpt-5.3-codex") },
            isScreenRecordingGranted: { true },
            confirmNotice: { true },
            captureAndEncode: { AIImage(data: Data([1]), mimeType: "image/png") },
            readContext: { testContext() },
            makeTurns: { _, _, _, _ in fake },
            openLookScreen: {},
            closeLookScreen: { closedCount += 1 },
            openURL: { openedURLs.append($0); return true },
            openAISettings: {})
        coordinator.start()
        _ = await waitUntil { if case .ready = coordinator.phase { true } else { false } }
        coordinator.activate(.customAction("Open link"))
        let reportedNotOpened = await waitUntil {
            if case .ready(_, .failed(_, .timedOut, let receipts)) = coordinator.phase {
                return receipts.count == 1
                    && receipts[0].kind == .openURL(url: URL(string: "https://example.com/slow")!)
                    && receipts[0].outcome == .notOpened
            }
            return false
        }
        check(
            reportedNotOpened && openedURLs.isEmpty && closedCount == 0,
            "Timeout after approved open_url tells the user the link was not opened")
    }
}

@main
struct LookCoordinatorTests {
    static func main() async {
        await runAll()
        if failures > 0 {
            fputs("LookCoordinatorTests: \(failures) failure(s)\n", stderr)
            exit(1)
        }
        print("✓ LookCoordinatorTests")
    }
}
