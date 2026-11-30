import SwiftUI

struct LookScreen: PaletteScreen {
    let coordinator: LookCoordinator
    let vm: PaletteState

    var rows: [LookRow] {
        LookRow.rows(for: coordinator.phase, query: vm.query)
    }

    var hidesSearchField: Bool {
        switch coordinator.phase {
        case .ready(_, .idle): false
        default: true
        }
    }

    var primaryActionTitle: String {
        guard rows.indices.contains(vm.selection) else { return String(localized: "Run Action") }
        switch rows[vm.selection] {
        case .openScreenRecordingSettings: return String(localized: "Open Settings")
        case .relaunchApp: return String(localized: "Quit & Reopen")
        case .openAISettings: return String(localized: "Open AI Settings")
        case .retryCapture: return String(localized: "Try Again")
        case .customAction, .suggestion: return String(localized: "Run Action")
        case .loadingSuggestions, .noSuggestions, .suggestionsFailed: return String(localized: "Run Action")
        }
    }

    func hasPrimaryAction(at selection: Int) -> Bool {
        rows.indices.contains(selection) && rows[selection].isActivatable
    }

    func hasActions(at selection: Int) -> Bool { false }

    func activate(at selection: Int) {
        guard rows.indices.contains(selection) else { return }
        coordinator.activate(rows[selection]) { vm.query = "" }
    }

    func secondary(at selection: Int) -> Bool { false }

    func body(selection: Int, scroll: ScrollIntent) -> AnyView {
        AnyView(
            LookBodyView(
                phase: coordinator.phase,
                rows: rows,
                selection: selection,
                onActivate: { row in coordinator.activate(row) { vm.query = "" } }
            )
        )
    }
}

private struct LookBodyView: View {
    @Environment(\.metrics) private var metrics
    let phase: LookPhase
    let rows: [LookRow]
    let selection: Int
    let onActivate: (LookRow) -> Void

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            providerFooter
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .idle:
            EmptyResults(text: String(localized: "Ready to look at the screen"))
        case .capturing:
            EmptyResults(text: String(localized: "Capturing screen…"))
        case .needsPermission, .noCodex, .captureFailed:
            rowList
        case .ready(_, .idle):
            rowList
        case .ready(_, let act):
            LookActResultView(act: act)
        }
    }

    private var rowList: some View {
        ScrollView {
            LazyVStack(spacing: metrics.spacing.xxs) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    LookRowView(row: row, selected: index == selection)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if row.isActivatable { onActivate(row) }
                        }
                }
            }
            .padding(.horizontal, metrics.spacing.md)
            .padding(.vertical, metrics.spacing.sm)
        }
    }

    private var providerFooter: some View {
        HStack {
            Spacer(minLength: 0)
            Text("OpenAI (Codex)")
                .font(metrics.typography.rowTrailing)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, metrics.spacing.lg)
        .padding(.bottom, metrics.size.bottomBarHeight + metrics.spacing.xs)
    }
}

private struct LookRowView: View {
    @Environment(\.metrics) private var metrics
    let row: LookRow
    let selected: Bool
    @State private var hovered = false

    private var fill: Color {
        if selected, row.isActivatable { return Theme.Colors.selection }
        if hovered, row.isActivatable { return Theme.Colors.rowHover }
        return .clear
    }

    var body: some View {
        HStack(spacing: metrics.spacing.lg) {
            icon
                .frame(width: metrics.size.resultRowIcon, height: metrics.size.resultRowIcon)
            labels
            Spacer(minLength: 0)
        }
        .padding(.horizontal, metrics.spacing.md)
        .padding(.vertical, metrics.spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: metrics.radius.row, style: .continuous)
                .fill(fill)
        )
        .armedHover($hovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected && row.isActivatable ? .isSelected : [])
    }

    @ViewBuilder
    private var icon: some View {
        let iconSize = metrics.size.resultRowIcon - metrics.spacing.xs * 2
        switch row {
        case .openScreenRecordingSettings:
            SymbolImage(name: "rectangle.dashed.badge.record", size: iconSize, monochrome: true)
                .foregroundStyle(.secondary)
        case .relaunchApp:
            SymbolImage(name: "arrow.clockwise", size: iconSize, monochrome: true)
                .foregroundStyle(.secondary)
        case .openAISettings, .retryCapture, .suggestionsFailed:
            SymbolImage(name: "exclamationmark.triangle", size: iconSize, monochrome: true)
                .foregroundStyle(.secondary)
        case .customAction:
            SymbolImage(name: "text.viewfinder", size: iconSize, monochrome: true)
                .foregroundStyle(.secondary)
        case .suggestion(_, let suggestion):
            SymbolImage(name: suggestion.symbol, size: iconSize, monochrome: true)
                .foregroundStyle(.secondary)
        case .loadingSuggestions:
            ProgressView()
                .controlSize(.small)
        case .noSuggestions:
            SymbolImage(name: "text.viewfinder", size: iconSize, monochrome: true)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var labels: some View {
        switch row {
        case .openScreenRecordingSettings:
            twoLine(
                title: String(localized: "Screen Recording is needed to see what is on screen"),
                detail: String(localized: "Open System Settings to grant Screen Recording, then reopen."))
        case .relaunchApp:
            twoLine(
                title: String(localized: "Quit & Reopen"),
                detail: String(localized: "macOS applies a new Screen Recording grant after reopening."))
        case .openAISettings(let readiness):
            twoLine(
                title: Self.codexMessage(for: readiness),
                detail: String(localized: "Open Settings › AI"))
        case .retryCapture(let message):
            twoLine(title: message, detail: String(localized: "Press Return to try again."))
        case .customAction(let text):
            twoLine(title: text, detail: String(localized: "Run your own action"))
        case .suggestion(_, let suggestion):
            twoLine(title: suggestion.title, detail: suggestion.detail)
        case .loadingSuggestions:
            twoLine(
                title: String(localized: "Looking at screen…"),
                detail: String(localized: "Type your own action above at any time."))
        case .noSuggestions:
            twoLine(
                title: String(localized: "No suggestions for this screen"),
                detail: String(localized: "Type your own action above."))
        case .suggestionsFailed(let error):
            twoLine(
                title: LookErrorCopy.message(for: error),
                detail: String(localized: "You can still type your own action above."))
        }
    }

    private func twoLine(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
            Text(verbatim: title)
                .font(metrics.typography.rowTitle)
                .lineLimit(1)
                .truncationMode(.tail)
            if !detail.isEmpty {
                Text(verbatim: detail)
                    .font(metrics.typography.rowTrailing)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
        }
        .layoutPriority(1)
    }

    private static func codexMessage(for readiness: LookCodexReadiness) -> String {
        switch readiness {
        case .ready: String(localized: "Codex is ready.")
        case .aiDisabled: String(localized: "Turn on AI in Settings to use Look.")
        case .codexDisabled: String(localized: "Turn on Codex in Settings › AI to use Look.")
        case .notInstalled: String(localized: "Install Codex CLI to use Look.")
        case .signedOut: String(localized: "Sign in to Codex to use Look.")
        case .starting: String(localized: "Checking Codex sign-in…")
        case .unavailable(let message): message.isEmpty ? String(localized: "Codex is unavailable.") : message
        }
    }
}

private struct LookActResultView: View {
    @Environment(\.metrics) private var metrics
    let act: LookActPhase

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: metrics.spacing.md) {
                header
                if !act.receipts.isEmpty {
                    VStack(alignment: .leading, spacing: metrics.spacing.xs) {
                        ForEach(act.receipts) { receipt in
                            receiptRow(receipt)
                        }
                    }
                }
                resultBody
            }
            .padding(.horizontal, metrics.spacing.lg)
            .padding(.vertical, metrics.spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var header: some View {
        switch act {
        case .idle:
            EmptyView()
        case .running(let title):
            HStack(spacing: metrics.spacing.sm) {
                ProgressView().controlSize(.small)
                Text(verbatim: title)
                    .font(metrics.typography.rowTitle)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Text("Esc to stop")
                    .font(metrics.typography.rowTrailing)
                    .foregroundStyle(.secondary)
            }
        case .completed(let title, _, _):
            Text(verbatim: title)
                .font(metrics.typography.rowTitle)
                .lineLimit(1)
                .truncationMode(.tail)
        case .failed(let title, _, _):
            Text(verbatim: title)
                .font(metrics.typography.rowTitle)
                .lineLimit(1)
                .truncationMode(.tail)
        case .cancelled(let title, _):
            HStack(spacing: metrics.spacing.sm) {
                Text(verbatim: title)
                    .font(metrics.typography.rowTitle)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Text("Stopped")
                    .font(metrics.typography.rowTrailing)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func receiptRow(_ receipt: LookToolReceipt) -> some View {
        HStack(alignment: .top, spacing: metrics.spacing.sm) {
            SymbolImage(
                name: Self.receiptSymbol(for: receipt),
                size: metrics.size.resultRowIcon - metrics.spacing.sm,
                monochrome: true
            )
            .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                Text(Self.receiptLabel(for: receipt))
                    .font(metrics.typography.rowTrailing)
                    .foregroundStyle(.secondary)
                if !receipt.preview.isEmpty {
                    Text(verbatim: receipt.preview)
                        .font(metrics.typography.rowTitle)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private static func receiptSymbol(for receipt: LookToolReceipt) -> String {
        switch (receipt.kind, receipt.outcome) {
        case (.copyText, .succeeded): "doc.on.doc"
        case (.calendarDraftEvent, .succeeded): "calendar"
        case (.mailDraft, .succeeded): "envelope"
        case (.openURL, .succeeded): "safari"
        case (.openURL, .declined): "hand.raised"
        case (.mapsDirections, .succeeded): "map"
        case (.reminderCreate, .succeeded): "checklist"
        case (.calendarCreateEvent, .succeeded): "calendar.badge.plus"
        case (.calendarRead, .succeeded): "calendar"
        case (.reminderCreate, .declined), (.calendarCreateEvent, .declined), (.calendarRead, .declined):
            "hand.raised"
        case (_, .notOpened): "xmark.circle"
        default: "exclamationmark.triangle"
        }
    }

    private static func receiptLabel(for receipt: LookToolReceipt) -> String {
        switch (receipt.kind, receipt.outcome) {
        case (.copyText, .succeeded): String(localized: "Copied to clipboard")
        case (.copyText, _): String(localized: "Couldn't copy to clipboard")
        case (.calendarDraftEvent, .succeeded): String(localized: "Opened the event editor")
        case (.calendarDraftEvent, .notOpened): String(localized: "Event editor was not opened")
        case (.calendarDraftEvent, _): String(localized: "Calendar is unavailable")
        case (.mailDraft, .succeeded): String(localized: "Opened email draft")
        case (.mailDraft, .notOpened): String(localized: "Email draft was not opened")
        case (.mailDraft, _): String(localized: "Couldn't open email draft")
        case (.openURL, .succeeded): String(localized: "Opened link in browser")
        case (.openURL, .declined): String(localized: "Declined opening link")
        case (.openURL, .notOpened): String(localized: "Link was not opened")
        case (.openURL, .failed): String(localized: "Couldn't open link")
        case (.mapsDirections, .succeeded): String(localized: "Opened directions in Maps")
        case (.mapsDirections, .notOpened): String(localized: "Directions were not opened")
        case (.mapsDirections, _): String(localized: "Couldn't open Apple Maps")
        case (.reminderCreate, .succeeded): String(localized: "Created reminder")
        case (.reminderCreate, .declined): String(localized: "Declined creating reminder")
        case (.reminderCreate, _): String(localized: "Couldn't create reminder")
        case (.calendarCreateEvent, .succeeded): String(localized: "Saved event to calendar")
        case (.calendarCreateEvent, .declined): String(localized: "Declined saving event")
        case (.calendarCreateEvent, _): String(localized: "Couldn't save event")
        case (.calendarRead, .succeeded): String(localized: "Sent calendar events to OpenAI")
        case (.calendarRead, .declined): String(localized: "Declined sending calendar events")
        case (.calendarRead, _): String(localized: "Couldn't read the calendar")
        }
    }

    @ViewBuilder
    private var resultBody: some View {
        switch act {
        case .idle, .running:
            EmptyView()
        case .completed(_, let reply, let receipts):
            if !reply.isEmpty {
                Text(verbatim: reply)
                    .font(metrics.typography.rowTitle)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if receipts.isEmpty {
                Text("Done.")
                    .font(metrics.typography.rowTitle)
                    .foregroundStyle(.secondary)
            }
        case .failed(_, let error, _):
            Text(LookErrorCopy.message(for: error))
                .font(metrics.typography.rowTitle)
                .foregroundStyle(.secondary)
        case .cancelled(_, let receipts):
            if receipts.isEmpty {
                Text("Action stopped.")
                    .font(metrics.typography.rowTitle)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private enum LookErrorCopy {
    static func message(for error: LookTurnError) -> String {
        switch error {
        case .unverifiedEndpoint:
            String(localized: "Refused: couldn't verify the OpenAI Codex endpoint.")
        case .timedOut:
            String(localized: "Look timed out after 60 seconds.")
        case .incompleteReply:
            String(localized: "Codex stopped before finishing.")
        case .invalidImage:
            String(localized: "The screenshot couldn't be sent.")
        case .other(let detail):
            detail.isEmpty ? String(localized: "Look failed. Try again.") : detail
        }
    }
}
