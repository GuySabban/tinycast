import AppKit
import SwiftUI

/// Tinycast's own dialogs; `NSAlert`'s nested run loop would let hotkeys stack them.
@MainActor
final class DialogController: NSObject, NSWindowDelegate {
    private let settings: AppSettings
    private let onPresentationChanged: (Bool) -> Void
    private var panel: DialogPanel?
    private var accessory: DialogAccessory?
    private var continuation: CheckedContinuation<Int, Never>?
    private let readGate = DialogReadGate()
    private var activeRequestID: UUID?
    private var activeRequest: DialogRequest?

    init(settings: AppSettings, onPresentationChanged: @escaping (Bool) -> Void) {
        self.settings = settings
        self.onPresentationChanged = onPresentationChanged
    }

    func confirm(
        title: String, message: String?, symbol: String?, tone: DialogTone, confirmTitle: String,
        confirmRole: DialogAction.Role, dismissTitle: String = String(localized: "Cancel")
    ) async -> Bool {
        let request = DialogRequest(
            title: title, message: message, symbol: symbol, tone: tone,
            actions: [
                DialogAction(title: confirmTitle, role: confirmRole),
                DialogAction(title: dismissTitle, role: .cancel)
            ],
            defaultIndex: 0, cancelIndex: 1)
        return await present(request) == 0
    }

    /// A confirmation whose facts sit in label and value columns instead of one block of text.
    func confirm(
        title: String, caption: String, details: [DialogDetail], symbol: String, confirmTitle: String
    ) async -> Bool {
        let request = DialogRequest(
            title: title, message: nil, symbol: symbol, tone: .neutral,
            actions: [
                DialogAction(title: confirmTitle, role: .standard),
                DialogAction(title: String(localized: "Cancel"), role: .cancel)
            ],
            defaultIndex: 0, cancelIndex: 1, accessory: .details(caption: caption, rows: details))
        return await present(request) == 0
    }

    /// More than two ways forward; `options` is in dispatch order and the last one is the cancel.
    func choose(
        title: String, message: String?, symbol: String?, tone: DialogTone,
        options: [DialogAction], defaultIndex: Int
    ) async -> Int {
        let request = DialogRequest(
            title: title, message: message, symbol: symbol, tone: tone, actions: options,
            defaultIndex: defaultIndex, cancelIndex: options.count - 1)
        return await present(request)
    }

    func notice(title: String, message: String, symbol: String, tone: DialogTone) async {
        let request = DialogRequest(
            title: title, message: message, symbol: symbol, tone: tone,
            actions: [DialogAction(title: String(localized: "OK"), role: .cancel)], defaultIndex: 0,
            cancelIndex: 0)
        _ = await present(request)
    }

    /// Something already went wrong, unlike `confirm`; true if recovery was taken.
    func reportFailure(
        title: String, message: String, symbol: String, recovery: String?
    ) async
        -> Bool
    {
        var actions = [DialogAction(title: String(localized: "OK"), role: .cancel)]
        if let recovery { actions.append(DialogAction(title: recovery)) }
        // ↵ lands on the recovery action when there is one to take, not on the OK dismissal.
        let recoveryIndex = recovery == nil ? nil : actions.count - 1
        let request = DialogRequest(
            title: title, message: message, symbol: symbol, tone: .danger,
            actions: actions, defaultIndex: recoveryIndex ?? 0, cancelIndex: 0)
        return await present(request) == recoveryIndex
    }

    func pickVolume(current: Float32) async -> Float32? {
        let volume = VolumeState(level: Double(current))
        let request = DialogRequest(
            title: String(localized: "Set Volume"),
            message: String(localized: "Choose the output volume."), symbol: "speaker.wave.2",
            tone: .neutral,
            actions: [
                DialogAction(title: String(localized: "Set Volume")),
                DialogAction(title: String(localized: "Cancel"), role: .cancel)
            ],
            defaultIndex: 0, cancelIndex: 1, accessory: .volume(volume))
        guard await present(request) == 0 else { return nil }
        return Float32(volume.level)
    }

    func fillSnippetArguments(
        snippetName: String, arguments: [SnippetTemplateEngine.MissingArgument]
    ) async -> [String: String]? {
        let state = SnippetArgumentsState(arguments: arguments)
        let request = DialogRequest(
            title: snippetName, message: nil, symbol: "curlybraces", tone: .neutral,
            actions: [
                DialogAction(title: String(localized: "Expand")),
                DialogAction(title: String(localized: "Cancel"), role: .cancel)
            ],
            defaultIndex: 0, cancelIndex: 1, accessory: .snippetArguments(state))
        guard await present(request) == 0 else { return nil }
        return state.values
    }

    func editClipboardText(_ text: String) async -> String? {
        let state = ClipboardEditState(text: text)
        let request = DialogRequest(
            title: String(localized: "Edit Entry"), message: String(localized: "⌘↵ saves."), symbol: nil,
            actions: [
                DialogAction(title: String(localized: "Save")),
                DialogAction(title: String(localized: "Cancel"), role: .cancel)
            ],
            defaultIndex: 0, cancelIndex: 1, accessory: .clipboardText(state))
        guard await present(request) == 0 else { return nil }
        return state.text
    }

    func present(_ request: DialogRequest) async -> Int {
        guard continuation == nil, !Task.isCancelled else { return request.cancelIndex }
        let requestID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: request.cancelIndex)
                    return
                }
                self.continuation = continuation
                self.activeRequestID = requestID
                self.activeRequest = request
                onPresentationChanged(true)
                let width = dialogWidth(for: request)
                let content = dialogHostingView(request: request, width: width)
                let panel = DialogPanel(content: content, cornerRadius: metrics.radius.panel)
                panel.handlesArrowKeys = request.accessory?.claimsArrowKeys ?? false
                panel.acceptsLineBreaks = request.accessory?.acceptsLineBreaks ?? false
                panel.handlesTabKey = request.accessory?.claimsTabKey ?? false
                panel.delegate = self
                panel.onKey = { [weak self] key in
                    guard let self else { return }
                    switch key {
                    case .cancel:
                        finish(request.cancelIndex)
                    case .confirm:
                        guard !readGate.isHeld else { return }
                        finish(request.defaultIndex)
                    case .increment, .decrement:
                        // Keying the slider lands on the same values Volume Up/Down produce.
                        guard case .volume(let volume) = request.accessory else { return }
                        volume.level = VolumeLevel.stepped(volume.level, up: key == .increment)
                    case .tab, .backtab:
                        guard case .snippetArguments(let arguments) = request.accessory else { return }
                        arguments.moveFocus(backwards: key == .backtab)
                    }
                }
                self.panel = panel
                accessory = request.accessory
                place(panel)
                // Non-activating like the palette: key focus without pulling the user out.
                panel.makeKeyAndOrderFront(nil)
                panel.orderFrontRegardless()
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelIfShowing(requestID: requestID)
            }
        }
    }

    private func cancelIfShowing(requestID: UUID) {
        guard activeRequestID == requestID, let request = activeRequest else { return }
        finish(request.cancelIndex)
    }

    private func dialogWidth(for request: DialogRequest) -> CGFloat {
        switch request.accessory {
        case .raycastBackup:
            return RaycastBackupNotice.width(metrics: metrics)
        case nil:
            if (request.message?.count ?? 0) > 120 { return max(metrics.size.dialogWidth, 520) }
            return metrics.size.dialogCompactWidth
        case .volume:
            return metrics.size.dialogCompactWidth
        case .snippetArguments(let arguments) where arguments.asksOnlyForChoices:
            return metrics.size.dialogCompactWidth
        case .snippetArguments, .clipboardText:
            return metrics.size.dialogWidth
        case .details:
            return max(metrics.size.dialogWidth, 520)
        }
    }

    private func dialogHostingView(request: DialogRequest, width: CGFloat) -> NSView {
        let onChoose: (Int) -> Void = { [weak self] index in
            guard let self, index != request.defaultIndex || !readGate.isHeld else { return }
            finish(index)
        }
        readGate.isHeld = false
        let full = hostingView(
            DialogView(request: request, width: width, onChoose: onChoose),
            width: width, minHeight: 0)
        let visibleHeight = NSScreen.underCursor?.visibleFrame.height ?? 800
        let maxDialogHeight = max(360, visibleHeight - 120)
        guard full.frame.height > maxDialogHeight else { return full }
        let maxMessageHeight = max(200, maxDialogHeight - 200)
        if case .details = request.accessory { readGate.isHeld = true }
        return hostingView(
            DialogView(
                request: request, width: width, maxMessageHeight: maxMessageHeight, readGate: readGate,
                onChoose: onChoose),
            width: width, minHeight: 0)
    }

    private func finish(_ index: Int) {
        guard let continuation else { return }
        self.continuation = nil
        activeRequestID = nil
        activeRequest = nil
        onPresentationChanged(false)
        let closing = panel
        panel = nil
        accessory = nil
        closing?.delegate = nil
        closing?.onKey = nil
        continuation.resume(returning: index)
        closing?.orderOut(nil)
    }

    private var metrics: InterfaceMetrics { settings.interfaceSize.metrics }

    private func hostingView(_ view: some View, width: CGFloat, minHeight: CGFloat) -> NSView {
        let hosting = NSHostingView(
            rootView: AnyView(view.environment(\.metrics, metrics).motionScope()))
        // Measure at the fixed width first: the message wraps, so height follows width.
        hosting.setFrameSize(NSSize(width: width, height: minHeight))
        let fitted = hosting.fittingSize
        hosting.setFrameSize(NSSize(width: width, height: max(fitted.height, minHeight)))
        return hosting
    }

    private func place(_ panel: NSPanel) {
        guard let visible = NSScreen.underCursor?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(
            NSPoint(
                x: visible.midX - size.width / 2,
                y: visible.midY - size.height / 2 + visible.height * Self.centerLift))
    }

    /// Optical centering: an exactly centred dialog reads low, as the palette would.
    private static let centerLift: CGFloat = 0.08
    // MARK: - NSWindowDelegate

    /// After AppKit's own first-responder pick, which a view's focus request can't outlast.
    func windowDidBecomeKey(_ notification: Notification) {
        guard let panel, notification.object as? NSWindow === panel else { return }
        // A text field must be made first responder by AppKit; SwiftUI's request for one is lost.
        if case .snippetArguments(let arguments) = accessory,
            arguments.arguments.first?.options.isEmpty == false
        {
            arguments.focusFirstArgument()
        } else {
            panel.focusFirstTextField()
        }
    }

    /// Click-away resolves as a dismissal rather than leaving an orphaned dialog behind.
    func windowDidResignKey(_ notification: Notification) {
        guard let panel, notification.object as? NSWindow === panel else { return }
        panel.onKey?(.cancel)
    }
}
