import SwiftUI

struct EventEditorView: View {
    @Bindable var editor: EventEditorSession
    let openMenuCorner: MenuPanelCorner?
    let openInputMenu: (PopoverMenuContent, MenuPanelCorner, Int) -> Void

    @Environment(CalendarCoordinator.self) private var coordinator
    @Environment(PaletteState.self) private var palette
    @Environment(\.metrics) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var focusedField: EventEditorSession.Field?
    @FocusState private var focusedControl: EventEditorSession.Field?
    @State private var menuFrames: [EventEditorSession.Field: CGRect] = [:]

    var body: some View {
        ScrollView {
            VStack(spacing: metrics.spacing.xxl) {
                FormRow("Title") {
                    FormTextInput(
                        text: $editor.draft.title, focused: titleFocused,
                        placeholder: String(localized: "Event title"),
                        label: String(localized: "Event title"), moveFocus: editor.advanceFocus
                    )
                    .frame(height: metrics.size.dialogButtonHeight)
                    .formFieldChrome(focused: focusedField == .title)
                }
                FormRow("Start") {
                    startChoice
                }
                FormRow("Duration") {
                    choice(
                        String(localized: "Duration"), field: .duration,
                        selection: $editor.draft.durationMinutes,
                        values: EventDraft.durationOptions(including: editor.draft.durationMinutes),
                        label: { EventDraft.label(duration: $0, locale: .current) })
                }
                if let location = editor.draft.trimmedLocation {
                    FormRow("Location") {
                        Text(verbatim: location)
                            .foregroundStyle(Theme.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
                if let notes = editor.draft.trimmedNotes {
                    FormRow("Notes") {
                        Text(verbatim: notes)
                            .foregroundStyle(Theme.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
                FormRow {
                    Text("The event will be added to your default calendar.")
                        .font(metrics.typography.rowTrailing)
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(metrics.typography.rowTitle)
            .foregroundStyle(Theme.Colors.textPrimary)
            .padding(.horizontal, metrics.spacing.xxxl * 2)
            .padding(.vertical, metrics.spacing.md)
        }
        .scrollClipDisabled()
        .edgeDissolve()
        .focusEffectDisabled()
        .task(id: palette.focusToken) {
            palette.noteEditingField(true)
            await Task.yield()
            guard !Task.isCancelled else { return }
            focusedField = editor.focusedField
        }
        .onChange(of: editor.focusedField) { _, field in focusedField = field }
        .onChange(of: focusedField) { _, field in
            if let field { editor.focusedField = field }
            focusedControl = field == .title ? nil : field
        }
        .onChange(of: focusedControl) { _, field in
            if let field { focusedField = field }
        }
        .onDisappear {
            coordinator.editorDidClose(editor)
            palette.noteEditingField(false)
        }
    }

    private var titleFocused: Binding<Bool> {
        Binding(
            get: { focusedField == .title },
            set: { value in
                if value { focusedField = .title } else if focusedField == .title { focusedField = nil }
            })
    }

    @ViewBuilder
    private var startChoice: some View {
        if let fixed = editor.draft.fixedStart {
            let fixedLabel = EventDraft.label(fixedStart: fixed, locale: .current)
            let frame = menuFrames[.start] ?? .zero
            choiceField(String(localized: "Start"), field: .start, valueLabel: fixedLabel) {
                let items =
                    [PopoverMenuItem(title: fixedLabel, icon: .blank) { editor.draft.fixedStart = fixed }]
                    + EventDraft.startOffsets.map { offset in
                        PopoverMenuItem(
                            title: EventDraft.label(startOffset: offset, locale: .current), icon: .blank
                        ) {
                            editor.draft.fixedStart = nil
                            editor.draft.startOffsetMinutes = offset
                        }
                    }
                openInputMenu(PopoverMenuContent(items: items), .belowControl(frame), 0)
            }
        } else {
            choice(
                String(localized: "Start"), field: .start,
                selection: $editor.draft.startOffsetMinutes,
                values: EventDraft.startOffsets,
                label: { EventDraft.label(startOffset: $0, locale: .current) })
        }
    }

    private func choice(
        _ title: String, field: EventEditorSession.Field, selection: Binding<Int>,
        values: [Int], label: @escaping (Int) -> String
    ) -> some View {
        let frame = menuFrames[field] ?? .zero
        return choiceField(title, field: field, valueLabel: label(selection.wrappedValue)) {
            let items = values.map { value in
                PopoverMenuItem(title: label(value), icon: .blank) { selection.wrappedValue = value }
            }
            openInputMenu(
                PopoverMenuContent(items: items), .belowControl(frame),
                values.firstIndex(of: selection.wrappedValue) ?? 0)
        }
    }

    private func choiceField(
        _ title: String, field: EventEditorSession.Field, valueLabel: String,
        open: @escaping () -> Void
    ) -> some View {
        let frame = menuFrames[field] ?? .zero
        let isOpen = openMenuCorner == .belowControl(frame)
        return HStack {
            Text(valueLabel)
            Spacer()
            Image(systemName: "chevron.down")
                .font(metrics.typography.disclosure)
                .foregroundStyle(Theme.Colors.textSecondary)
                .rotationEffect(.degrees(isOpen ? 180 : 0))
                .animation(reduceMotion ? nil : Theme.MenuMotion.chevronAnimation, value: isOpen)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, metrics.spacing.xl)
        .frame(height: metrics.size.dialogButtonHeight)
        .contentShape(.rect)
        .onTapGesture(perform: open)
        .focusable()
        .focused($focusedControl, equals: field)
        .onKeyPress(keys: [.return, .space, .downArrow]) { _ in
            open()
            return .handled
        }
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
        } action: {
            menuFrames[field] = $0
        }
        .formFieldChrome(focused: focusedField == field)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(valueLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
    }
}
