import AppKit
@preconcurrency import ApplicationServices
import Foundation

@MainActor
protocol LookTurnSession: AnyObject {
    func suggest() async throws -> [LookSuggestion]
    func act(_ action: LookPrompt.ChosenAction) async throws -> LookTurns.ActResult
}

extension LookTurns: LookTurnSession {}

/// Owns a Look from trigger through capture, suggest, act, cancellation, and image disposal.
@MainActor
@Observable
final class LookCoordinator {
    let settings: LookSettingsStore
    private(set) var phase: LookPhase = .idle

    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var turns: (any LookTurnSession)?
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var suggestTask: Task<Void, Never>?
    @ObservationIgnored private var actTask: Task<Void, Never>?
    @ObservationIgnored private var didRequestScreenRecording = false

    @ObservationIgnored private let resolveCodex: @MainActor () -> LookCodexReadiness
    @ObservationIgnored private let refreshCodex: @MainActor () -> Void
    @ObservationIgnored private let codexLaunch: @MainActor () -> InstalledAILaunch
    @ObservationIgnored private let isScreenRecordingGranted: @MainActor () -> Bool
    @ObservationIgnored private let requestScreenRecording: @MainActor () -> Void
    @ObservationIgnored private let openScreenRecordingSettings: @MainActor () -> Void
    @ObservationIgnored private let confirmNotice: @MainActor () async -> Bool
    @ObservationIgnored private let captureAndEncode: @MainActor () async throws -> AIImage
    @ObservationIgnored private let readContext: @MainActor () -> LookPrompt.Context
    @ObservationIgnored private let makeTurns:
        @MainActor (AIImage, LookPrompt.Context, String, InstalledAILaunch) -> any LookTurnSession
    @ObservationIgnored private let openLookScreen: @MainActor () -> Void
    @ObservationIgnored private let closeLookScreen: @MainActor () -> Void
    @ObservationIgnored private let openCalendarDraft: @MainActor (EventDraft) -> Bool
    @ObservationIgnored private let openMailDraft: @MainActor (URL) -> Bool
    @ObservationIgnored private let openURL: @MainActor (URL) -> Bool
    @ObservationIgnored private let openMapsDirections: @MainActor (URL) -> Bool
    @ObservationIgnored private let openAISettings: @MainActor () -> Void
    @ObservationIgnored private let relaunchApp: @MainActor () -> Void
    @ObservationIgnored private let syncCommandVisibility: @MainActor (Bool) -> Void

    init(
        settings: LookSettingsStore,
        resolveCodex: @escaping @MainActor () -> LookCodexReadiness,
        refreshCodex: @escaping @MainActor () -> Void = {},
        codexLaunch: @escaping @MainActor () -> InstalledAILaunch = { .init() },
        isScreenRecordingGranted: @escaping @MainActor () -> Bool = { ScreenRecordingPermission.isGranted() },
        requestScreenRecording: @escaping @MainActor () -> Void = { ScreenRecordingPermission.request() },
        openScreenRecordingSettings: @escaping @MainActor () -> Void = {
            ScreenRecordingPermission.openSettings()
        },
        confirmNotice: @escaping @MainActor () async -> Bool,
        captureAndEncode: @escaping @MainActor () async throws -> AIImage = {
            try await LookCoordinator.captureUnderPointer()
        },
        readContext: @escaping @MainActor () -> LookPrompt.Context,
        toolHandlers: LookToolServer.Handlers = .init(copyText: { Paster.copyPlainText($0) }),
        makeTurns: (@MainActor (AIImage, LookPrompt.Context, String, InstalledAILaunch) ->
            any LookTurnSession)? = nil,
        openLookScreen: @escaping @MainActor () -> Void,
        closeLookScreen: @escaping @MainActor () -> Void = {},
        openCalendarDraft: @escaping @MainActor (EventDraft) -> Bool = { _ in false },
        openMailDraft: @escaping @MainActor (URL) -> Bool = { _ in false },
        openURL: @escaping @MainActor (URL) -> Bool = { _ in false },
        openMapsDirections: @escaping @MainActor (URL) -> Bool = { _ in false },
        openAISettings: @escaping @MainActor () -> Void,
        relaunchApp: @escaping @MainActor () -> Void = {},
        syncCommandVisibility: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        self.settings = settings
        self.resolveCodex = resolveCodex
        self.refreshCodex = refreshCodex
        self.codexLaunch = codexLaunch
        self.isScreenRecordingGranted = isScreenRecordingGranted
        self.requestScreenRecording = requestScreenRecording
        self.openScreenRecordingSettings = openScreenRecordingSettings
        self.confirmNotice = confirmNotice
        self.captureAndEncode = captureAndEncode
        self.readContext = readContext
        self.makeTurns = makeTurns ?? { image, context, model, launch in
            LookTurns(image: image, context: context, model: model, launch: launch, handlers: toolHandlers)
        }
        self.openLookScreen = openLookScreen
        self.closeLookScreen = closeLookScreen
        self.openCalendarDraft = openCalendarDraft
        self.openMailDraft = openMailDraft
        self.openURL = openURL
        self.openMapsDirections = openMapsDirections
        self.openAISettings = openAISettings
        self.relaunchApp = relaunchApp
        self.syncCommandVisibility = syncCommandVisibility
    }

    var isEnabled: Bool { settings.isEnabled }
    var isActing: Bool { phase.isActing }

    func setEnabled(_ enabled: Bool) {
        settings.isEnabled = enabled
        applyEnabled()
    }

    func reloadSettings() {
        if settings.reload() { applyEnabled() }
    }

    func applyEnabled() {
        syncCommandVisibility(settings.isEnabled)
        if !settings.isEnabled {
            cancelAndReset()
            closeLookScreen()
        }
    }

    func bind(to palette: PaletteState) {
        palette.onModeChanged = { [weak self] oldMode, newMode in
            if oldMode == .look, newMode != .look {
                self?.cancelAndReset()
            }
        }
    }

    func start() {
        guard settings.isEnabled else { return }
        cancelTasksAndDropTurns()
        let gen = generation

        let readiness = resolveCodex()
        guard case .ready(let model) = readiness else {
            if readiness == .starting { refreshCodex() }
            phase = .noCodex(readiness)
            openLookScreen()
            return
        }

        guard isScreenRecordingGranted() else {
            if !didRequestScreenRecording {
                didRequestScreenRecording = true
                requestScreenRecording()
            }
            phase = .needsPermission
            openLookScreen()
            return
        }

        startTask = Task { [weak self] in
            guard let self else { return }
            if !self.settings.hasAcceptedNotice {
                let accepted = await self.confirmNotice()
                guard !Task.isCancelled, self.generation == gen else { return }
                guard accepted else {
                    self.phase = .idle
                    return
                }
                self.settings.hasAcceptedNotice = true
            }

            let context = self.readContext()
            self.phase = .capturing
            let image: AIImage
            do {
                image = try await self.captureAndEncode()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.generation == gen else { return }
                self.phase = .captureFailed(Self.captureErrorMessage(error))
                self.openLookScreen()
                return
            }
            guard !Task.isCancelled, self.generation == gen else { return }

            let session = self.makeTurns(image, context, model, self.codexLaunch())
            self.turns = session
            self.phase = .ready(suggestions: .loading, act: .idle)
            self.openLookScreen()
            self.beginSuggest(session: session, generation: gen)
        }
    }

    func activate(_ row: LookRow, clearQuery: () -> Void = {}) {
        switch row {
        case .openScreenRecordingSettings:
            openScreenRecordingSettings()
        case .relaunchApp:
            relaunchApp()
        case .openAISettings:
            openAISettings()
        case .retryCapture:
            start()
        case .customAction(let text):
            clearQuery()
            runAct(.custom(text), title: text)
        case .suggestion(_, let suggestion):
            clearQuery()
            runAct(.suggestion(suggestion), title: suggestion.title)
        case .loadingSuggestions, .noSuggestions, .suggestionsFailed:
            return
        }
    }

    func runAct(_ action: LookPrompt.ChosenAction, title: String) {
        guard case .ready(let suggestions, .idle) = phase, let session = turns else { return }
        suggestTask?.cancel()
        suggestTask = nil
        let gen = generation
        phase = .ready(suggestions: suggestions, act: .running(actionTitle: title))
        actTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await session.act(action)
                guard self.generation == gen else { return }
                self.applyAct(.completed(actionTitle: title, reply: result.reply, receipts: result.receipts))
                self.completeHandOverIfNeeded(actionTitle: title, reply: result.reply, receipts: result.receipts)
            } catch let failure as LookTurns.ActFailure {
                guard self.generation == gen else { return }
                let settled = failure.receipts.map { receipt in
                    receipt.handsOverToAnotherWindow
                        ? LookToolReceipt(id: receipt.id, kind: receipt.kind, outcome: .notOpened)
                        : receipt
                }
                if failure.underlying is CancellationError {
                    self.applyAct(.cancelled(actionTitle: title, receipts: settled))
                } else {
                    self.applyAct(.failed(
                        actionTitle: title, error: Self.mapError(failure.underlying), receipts: settled))
                }
            } catch is CancellationError {
                guard self.generation == gen else { return }
                self.applyAct(.cancelled(actionTitle: title, receipts: []))
            } catch {
                guard self.generation == gen else { return }
                self.applyAct(.failed(actionTitle: title, error: Self.mapError(error), receipts: []))
            }
        }
    }

    @discardableResult
    func cancelRunningAct() -> Bool {
        guard isActing else { return false }
        actTask?.cancel()
        return true
    }

    func cancelAndReset() {
        cancelTasksAndDropTurns()
        phase = .idle
    }

    func paletteDidHide() {
        cancelAndReset()
    }

    private func beginSuggest(session: any LookTurnSession, generation gen: Int) {
        suggestTask = Task { [weak self] in
            guard let self else { return }
            do {
                let suggestions = try await session.suggest()
                guard !Task.isCancelled, self.generation == gen else { return }
                if case .ready(_, let act) = self.phase {
                    self.phase = .ready(suggestions: .loaded(suggestions), act: act)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.generation == gen else { return }
                if case .ready(_, let act) = self.phase {
                    self.phase = .ready(suggestions: .failed(Self.mapError(error)), act: act)
                }
            }
        }
    }

    private func applyAct(_ act: LookActPhase) {
        if case .ready(let suggestions, _) = phase {
            phase = .ready(suggestions: suggestions, act: act)
        }
    }

    private func completeHandOverIfNeeded(
        actionTitle: String, reply: String, receipts: [LookToolReceipt]
    ) {
        guard let index = receipts.firstIndex(where: \.handsOverToAnotherWindow) else { return }
        let handOver = receipts[index]
        let opened: Bool
        switch handOver.kind {
        case .copyText, .reminderCreate, .calendarRead, .calendarCreateEvent:
            return
        case .calendarDraftEvent(let title, let start, let duration, let location, let notes):
            let draft = EventDraft(
                title: title, durationMinutes: duration, fixedStart: start,
                location: location, notes: notes)
            opened = openCalendarDraft(draft)
            if opened { return }
        case .mailDraft(_, _, let url):
            opened = openMailDraft(url)
        case .openURL(let url):
            opened = openURL(url)
        case .mapsDirections(_, let url):
            opened = openMapsDirections(url)
        }
        if opened {
            cancelAndReset()
            closeLookScreen()
        } else {
            var updated = receipts
            updated[index] = LookToolReceipt(id: handOver.id, kind: handOver.kind, outcome: .failed)
            applyAct(.completed(actionTitle: actionTitle, reply: reply, receipts: updated))
        }
    }

    private func cancelTasksAndDropTurns() {
        generation += 1
        startTask?.cancel()
        startTask = nil
        suggestTask?.cancel()
        suggestTask = nil
        actTask?.cancel()
        actTask = nil
        turns = nil
    }

    static func mapError(_ error: any Error) -> LookTurnError {
        if let failure = error as? LookTurns.Failure {
            switch failure {
            case .unverifiedEndpoint: return .unverifiedEndpoint
            case .timedOut: return .timedOut
            case .incompleteReply: return .incompleteReply
            case .invalidImage: return .invalidImage
            case .alreadyStarted: return .other(String(localized: "This Look already ran."))
            }
        }
        return .other(error.localizedDescription)
    }

    private static func captureErrorMessage(_ error: any Error) -> String {
        if let failure = error as? ScreenCapturer.Failure {
            switch failure {
            case .noDisplay: return String(localized: "No display found under the pointer.")
            case .tooLarge: return String(localized: "The screenshot was too large to send.")
            case .encoding: return String(localized: "Couldn't encode the screenshot.")
            }
        }
        return String(localized: "Couldn't capture the screen.")
    }

    static func captureUnderPointer() async throws -> AIImage {
        guard let display = ScreenCapturer.displayUnderPointer() else {
            throw ScreenCapturer.Failure.noDisplay
        }
        let image = try await ScreenCapturer.capture(display: display)
        return try await ScreenCapturer.encode(image)
    }

    static func currentContext(targetApp: NSRunningApplication?) -> LookPrompt.Context {
        let ownPID = NSRunningApplication.current.processIdentifier
        let candidate = targetApp ?? FrontmostApp.current
        let app = candidate?.processIdentifier == ownPID ? nil : candidate
        let windowTitle: String =
            if let app, Permissions.isAccessibilityTrusted() {
                Self.focusedWindowTitle(pid: app.processIdentifier) ?? ""
            } else {
                ""
            }
        return LookPrompt.Context(
            appName: app?.localizedName ?? "",
            bundleID: app?.bundleIdentifier ?? "",
            windowTitle: windowTitle,
            date: Date(),
            timeZone: .current,
            language: Locale.preferredLanguages.first ?? "en",
            tools: LookTool.actTools
        )
    }

    private static func focusedWindowTitle(pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var windowValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &windowValue) == .success,
            let windowValue, CFGetTypeID(windowValue) == AXUIElementGetTypeID()
        else { return nil }
        // swiftlint:disable:next force_cast
        let window = windowValue as! AXUIElement
        var titleValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleValue) == .success else {
            return nil
        }
        return titleValue as? String
    }
}
