# Fork ledger

Every line the fork changes in an upstream file. On a merge conflict, check here what each line is for
before resolving it. New files the fork owns (`Scripts/fork/`, `docs/planning/`) are not listed.

## Changed lines

| Task | File | Symbol | Change | Why |
| --- | --- | --- | --- | --- |
| 2 | `project.yml` | `settings.configs.Release.TINYCAST_BUNDLE_IDENTIFIER` | Added `io.github.guysabban.spotcast` | Upstream's updater only follows `com.abueammar.tinycast` since v0.12.15 (`com.tinycast.app` before; `ReleaseChannel`), so a renamed Release build is a local build and is never offered upstream's release (risk R1, D1) |
| 2 | `project.yml` | `settings.configs.Release.TINYCAST_URL_SCHEME` | Added `spotcast` | Links must not land in an installed upstream Tinycast, which owns `tinycast` (D1) |
| 2 | `project.yml` | `targets.Tinycast.settings.configs.Release` | Added the `Release:` key next to `Debug:` | Holds the Release-only product name below |
| 2 | `project.yml` | `targets.Tinycast.settings.configs.Release.PRODUCT_NAME` | Added `PRODUCT_NAME: Spotcast` | Gives the app its own name (D1). `DICTATION_EXECUTABLE_NAME` stays upstream's because `DictationWorker` hard-codes it |
| 2 | `Tinycast/Features/Extensions/Model/ExtensionDeepLink.swift` | the accepted-schemes array | Added `"spotcast"` | Without it, extension links on the fork's scheme are dropped |
| 2 | `Tinycast/Features/Launcher/Service/AppIndex.swift` | `suggestions(from:usage:hotKeys:)`, the `eligible` filter | Added `&& $0.bundleID != Bundle.main.bundleIdentifier` | Keeps the running app out of its own Suggestions. `ownBundlePrefix` only covers `com.tinycast.`, which Debug builds still use, so it stays |
| 3 | `Tinycast/Features/Launcher/UI/FallbackCoordinator.swift` | `isAvailable(_:)`, the `.runShellCommand` arm | `return true` became `return settings.customCommandsEnabled` | Typed text reaches a shell only while Custom Commands is on (risk R2) |
| 3 | `Tinycast/Features/Launcher/UI/FallbackCoordinator.swift` | `isAvailable(_:)` | Deleted the comment above the `.runShellCommand` arm | It said the shell is not the Custom Commands switch's to hold, which is no longer true |
| 3 | `Tinycast/Features/CustomCommands/UI/CustomCommandCoordinator.swift` | `runShellCommand(_:)` | The one-line `Task` now opens with `guard await core.confirm(...)`, using the same title, message, symbol, "Run" title, `.neutral` tone and `.standard` role as `perform` | Every run, including the output window's Run Again, shows the exact text and asks first (risk R2). Reuses `perform`'s strings, so no new localization |
| P1.1 | `Scripts/run-tests.sh` | the `run` list, after `MCPStdioTests` | Added `PI=Tinycast/Features/PackageInstall` and a two-line `run PackageInstallTests` entry | Registers the install model's harness. Kept together at the end of the list so a merge resolves by keeping both sides |
| P1.2 | `Scripts/run-tests.sh` | the `run` list, after `PackageInstallTests` | Added a `run CaskIndexStoreTests` entry, three lines since step 3 added `CaskAPI.swift` to it | Registers the index store's harness, in the same block |
| P1.3 | `Scripts/run-tests.sh` | the `run` list, after `CaskIndexStoreTests` | Added a six-line `run PackageInstallServiceTests` entry | Registers the services' harness. It also compiles upstream's `BundleSignature`, `PseudoTerminal`, `ProcessExit` and `ShellCommandRunner`, so a merge that renames one breaks this entry |
| P1.6 | `Scripts/run-tests.sh` | the `run` list, after `PackageInstallServiceTests` | Added an eight-line `run PackageInstallCoordinatorTests` entry | Drives the coordinator's card path end to end; it also compiles upstream's `Signposts` |
| P1.7 | `Tinycast/Resources/Localizable.xcstrings` | 73 new keys, in sorted position | Added every install-feature string with all eight translations; `%lld installs` and `%lld installs this month` carry plural forms | Upstream's rule that every shipped string is translated. Added lines only: `xcstringstool sync` rewrites upstream's `"" : {}`, a whitespace-only line and the missing final newline, so those three were put back as upstream spells them. Expect the same after any future `sync-strings.sh` run |
| P1.5 | `Tinycast/Features/Launcher/UI/LauncherList.swift` | `LeadCard` | Added `case package(PackageCandidate)`, its `sectionTitle` ("Install") and `rowID` ("package-card") arms | The install card is a lead card like the calculator's |
| P1.5 | `Tinycast/Features/Launcher/UI/LauncherList.swift` | `LeadCardView.body` | Added the `.package` arm drawing `PackageInstallCard` | The card's look stays in `PackageInstall/UI/` |
| P1.5 | `Tinycast/Features/Launcher/UI/LauncherScreen.swift` | stored properties, `init` | Added `private let package: PackageCandidate?`, computed after `color` only when no calculation, colour or pinned row answers, and a `.package` branch in the `rows` chain before `meeting` | The card leads only for an install query; the calculator and colour cards keep priority |
| P1.5 | `Tinycast/Features/Launcher/UI/LauncherScreen.swift` | `Row` | Added `case package(PackageCandidate)` and its `id` arm | The card is a row, so the flat selection still indexes `rows` |
| P1.5 | `Tinycast/Features/Launcher/UI/LauncherScreen.swift` | `primaryActionTitle`, `isCardSelected`, `leadCard`, `actions(at:)`, `activate(at:)` | One `.package` arm each; `isCardSelected`'s first arm became `.calc, .meeting, .color, .package` | Each exhaustive switch must name the new row |
| P1.5 | `Tinycast/Features/Launcher/UI/LauncherScreen.swift` | `hasPrimaryAction(at:)` | Added `if case .package(let candidate) = … { return candidate.hasAction }` first | Loading, no-match and unavailable cards drive neither the pill nor ⌘K |
| P1.5 | `Tinycast/App/AppCore.swift` | stored properties | Added `packageInstallSettings` and `caskIndex` (cache at `AppPaths.caches()/cask-index.json`) | `AppCore` owns every long-lived object |
| P1.5 | `Tinycast/App/AppCore.swift` | lazy coordinators | Added `packageInstallCoordinator` before `fileSearchCoordinator` | The feature's action surface |
| P1.5 | `Tinycast/App/AppCore.swift` | `start()` | Added `packageInstallCoordinator.applyEnabled()` after `currencyRates.start()`, and `packageInstallCoordinator.refreshInstalled()` inside the existing `onLauncherShown` closure | Starts the index store; keeps the card's installed and missing states current per show |
| P1.5 | `Tinycast/Features/Launcher/Settings/ApplicationsSettingsView.swift` | `body` | Added `PackageInstallSettingsSection()` after `SearchScopesSection()` | The feature's switch (decision D7) |
| P1.8 | `Tinycast/Windows/HUD/HUDPresenter.swift` | `dismiss()`, `scheduleDismissal()`, new `fadeAway(_:)` | Both fade-outs now go through `fadeAway`, which sets `panel.contentView = nil` once the panel is ordered out | An ordered-out panel kept its SwiftUI view, so the progress pill's spinner kept animating unseen: about 50 MB of graphics memory and 6.6% idle CPU until the next message replaced it (`BASELINE.md`, step 8). Every install lookup shows that pill. An upstream bug, also reachable through Quick Actions and clipboard OCR; worth offering upstream |
| P2.2 | `Scripts/run-tests.sh` | the `run` list, after `PackageInstallCoordinatorTests` | Added `WS=Tinycast/Features/WebSearch` and a one-line `run WebSearchTests` entry | Registers the web results model's harness, in the same end-of-list block |
| P2.3 | `Scripts/run-tests.sh` | the `run` list, after `WebSearchTests` | Added a one-line `run WebSearchSessionTests` entry | Registers the provider and session harness, in the same end-of-list block |
| P2.4 | `Scripts/run-tests.sh` | the `run` list, after `WebSearchSessionTests` | Added a two-line `run WebSearchSettingsTests` entry | Registers the settings harness, in the same end-of-list block. It also compiles upstream's `KeychainSecretStore`, so a merge that changes that file's API breaks this entry |
| P2.4 | `Tinycast/App/AppCore.swift` | stored properties | Added `webSearchSettings` after `packageInstallSettings` | `AppCore` owns every long-lived object; the Fallbacks section reads it from the environment |
| P2.4 | `Tinycast/Resources/Localizable.xcstrings` | 13 new keys, in sorted position | Added the web search settings strings with all eight translations | Same rule and the same `sync` rewrites as P1.7, put back as upstream spells them |
| P2.5 | `Scripts/run-tests.sh` | the `run` list, after `WebSearchSettingsTests` | Added a three-line `run WebSearchCoordinatorTests` entry | Drives the coordinator over the real store, Keychain scope, session and provider, in the same end-of-list block. It compiles upstream's `KeychainSecretStore` and `Signposts` |
| P2.5 | `Tinycast/App/AppCore.swift` | lazy coordinators | Added `webSearch` (the session, built with `WebSearchCoordinator.provider(for: webSearchSettings)`) and `webSearchCoordinator` before `fileSearchCoordinator` | `AppCore` owns the session; the coordinator's `init` points `webSearchSettings.onKeyRemoved` at `webSearch.forget()` |
| P2.5 | `Tinycast/Resources/Localizable.xcstrings` | 11 new keys, in sorted position | Added the web row, failure and menu strings with all eight translations | Same rule and the same `sync` rewrites as P1.7, put back as upstream spells them |
| P2.6 | `Tinycast/Features/Launcher/Model/CommandID.swift` | cases, `nameResource`, `sfSymbol` | Added `searchWeb = "command:search-web"`, its name "Search the Web" and the `magnifyingglass` symbol | The fallback takes its row name and glyph from a command |
| P2.6 | `Tinycast/Features/Launcher/Model/CommandID.swift` | `isQueryDriven` | Added `\|\| self == .searchWeb` | Never listed, ranked, pinned or bound as a standalone command, like Run Shell Command |
| P2.6 | `Tinycast/Features/Launcher/Model/Fallback.swift` | `Builtin`, `command`, `openVerb` | Added `case searchWeb` last, and one arm in each switch | Last, so a fresh install and an upgraded one both list it after Define Word |
| P2.6 | `Tinycast/Features/Launcher/UI/FallbackCoordinator.swift` | `run(_:query:)`, `isAvailable(_:)` | Added a `.searchWeb` arm to each: run calls `webSearchCoordinator.search`; available is `webSearchCoordinator.isAvailable` (on, with a key) | The fallback is offered only when a search can be sent |
| P2.6 | `Tinycast/Features/Launcher/UI/LauncherCoordinator.swift` | `run(_:)`, the query-driven arm | `.openInBrowser, .runShellCommand` became `.openInBrowser, .runShellCommand, .searchWeb` | Query-driven commands never run through this funnel |
| P2.6 | `Tinycast/Features/DeepLinks/Model/DeepLinkConsentPolicy.swift` | `requiresConsent(_:)` | Added `.searchWeb` to the consent arm | It would send text to a third party. It is query-driven, so no deep link reaches it today; the class is for the exhaustive switch |
| P2.6 | `Tests/HotKeyTests.swift` | the unbindable-commands check | `[.openInBrowser, .runShellCommand, .quit]` became `[.openInBrowser, .runShellCommand, .searchWeb, .quit]` | The roadmap's planned one-line harness edit: a query-driven command has no hotkey action |
| P2.6 | `Tinycast/Features/Launcher/UI/LauncherList.swift` | `web`, `WebSection`, `Row`, `webRows`, `rows`, `body` | Added `var web: WebSection?` after `files`, the `WebSection` struct, `case web(WebSearchRow, index:)` and its `id` arm, `webRows` (a "Web" header and the rows), `fileRows + webRows + fallbackRows`, `&& web == nil` in the empty check, and a `.web` arm drawing `WebSearchRowView` | The section sits between files and fallbacks; its look stays in `WebSearch/UI/` |
| P2.6 | `Tinycast/Features/Launcher/UI/LauncherScreen.swift` | stored properties, `init` | Added `private let web: [WebSearchRow]`, read from `webSearchCoordinator.launcherRows(for:)` (not gated on a pinned row, since the fallbacks are not), and `+ web.map(Row.web)` before the fallbacks | Rows come from memory only, so typing never sends a request |
| P2.6 | `Tinycast/Features/Launcher/UI/LauncherScreen.swift` | `Row`, `primaryActionTitle`, `isCardSelected`, `hasPrimaryAction(at:)`, `actions(at:)`, `activate(at:)` | Added `case web(WebSearchRow)` and one arm in each; a placeholder has no primary action; `activate` sends a Search the Web fallback to the new `searchWeb()`, and Return on No web results to Search Again (the owner's call) | Each exhaustive switch must name the new row |
| P2.6 | `Tinycast/Features/Launcher/UI/LauncherScreen.swift` | `actions(at:)`, the `.fallback` arm | Passes `run: searchWeb` for the Search the Web fallback | The Cmd-K item moves the selection as Return does |
| P2.6 | `Tinycast/Features/Launcher/UI/LauncherScreen.swift` | new `searchWeb()`, `selectFirstWebRow()`, `webSection`, `webRow(at:)`; `fileRow(at:)` | Added the four; `fileRow(at:)` now also subtracts `web.count`, wrapped to three lines | `searchWeb()` runs the fallback, then `selectFirstWebRow()` selects the first web row and calls `scrollToFollow()`; Search Again in a web row's menu does the same |
| P2.6 | `Tinycast/Features/Launcher/UI/LauncherScreen.swift` | new `move(_:axis:from:)` | Overrides `PaletteScreen`'s default, which returns nil; it adjusts only ↑/↓ into a placeholder past the first, through `WebSearchRow.landing` | Fewer rows can replace five placeholders, and the flat index would then fall on a fallback, so Return there would run, say, Quick AI |
| P2.6 | `Tinycast/Features/Launcher/UI/FallbackActionsMenu.swift` | `content(fallback:entry:query:core:)` | Added `run: (() -> Void)? = nil`; the primary item calls it when given, else `fallbackCoordinator.run` | The closure the roadmap names, so the screen can move the selection |
| P2.6 | `Tinycast/Features/Launcher/Settings/FallbacksSettingsView.swift` | `body` | Added `WebSearchSettingsSection()` after the fallbacks section | The feature's switch and key (decision D7) |
| P2.6 | `Tinycast/Resources/Localizable.xcstrings` | 2 new keys, in sorted position | Added "Search the Web" and "Web" with all eight translations | Same rule as P1.7. `sync-strings.sh` made no further change this time |
| Clipboard (v0.12.15) | `Tinycast/Features/Clipboard/Service/ClipboardManager.swift` | `poll()`, new `capture(on:sourceBundleID:)`, new `isStagedFilename(_:on:in:)` | Calls capture with the admitted pasteboard and source, separates the source app's staging root from the default volatile roots, and tries PNG/TIFF before plain text only when that text is the basename of a staged file URL with optional trailing whitespace (or there is no plain text) | An unreadable staged file plus its filename must not hide the pixels. Durable files and unrelated plain text keep priority; polling guards, rich-text fallback and image storage are unchanged |
| Clipboard (v0.12.15) | `Scripts/run-tests.sh` | fork harness block | Registered `StagedImageClipboardTests` with the shipped manager, store and pasteboard reader | Reproduces the filename-over-pixels bug on a private pasteboard without touching the user's clipboard |
| L4 | `Scripts/run-tests.sh` | fork harness block, after `StagedImageClipboardTests` | Added a one-line `run LookTests` entry | Compiles `Tinycast/Features/Look/Model/*.swift`, which is fork-owned |
| L5 | `Scripts/run-tests.sh` | after the fork harness block | Run the Node tool spike tests in the full suite or as `LookToolSpikeTests` | Tests the fork-only probe and live loopback offline, without Codex or screenshots of the user's screen |
| L7 | `Scripts/run-tests.sh` | fork harness block, after `LookTests` | Added a three-line `run LookCaptureTests` entry | Compiles the fork-owned Look model and service with upstream's `AIRequest`, `AITool` and `JSONValue`, so a merge that renames one breaks this entry |
| L8 | `Scripts/run-tests.sh` | fork harness block, `LookTests` | Extended `run LookTests` to also compile `AITool.swift` and `JSONValue.swift` | `LookSuggestion` and `LookTool` expose `JSONValue` schemas and `AITool` definitions, so a merge that renames either breaks this entry |
| L9 | `Scripts/run-tests.sh` | fork harness block | Narrowed the capture harness's service inputs; registered `LookToolServerTests`, `LookTurnsTests` and `LookCodexEndpointTests` | Compiles the shipped listener, clipboard sink and Codex route for the two turns with an offline app-server fixture and checks the endpoint policy directly |
| L9 | `Tinycast/Features/AI/Service/CodexAppServerClient.swift` | initializer, `foreignServerNames`, `launch`, `stop`, `interrupt` | Opt-in strict MCP name checks and identical config overrides for list/launch; cancel pending launch on stop; queue an interrupt without waiting for a reply | Fail closed as in the spike; the per-turn client can queue an interrupt before it closes stdin |
| L9 | `Tinycast/Features/AI/Service/CodexTurnRunner.swift` | `validateNewThread`, `prepareThread`, `interrupt` | Optional pre-input thread validation; send the existing interrupt through the synchronous client queue | Refuse a thread that reports a different provider before sending the screenshot; stop before tearing down the client |
| L9 | `Tinycast.xcodeproj/project.pbxproj` | generated Look groups and sources | Regenerated to include `LookCodexEndpoint`, `LookToolServer` and `LookTurns` | Includes the shipped code in the app target without changing the project settings |
| v0.17.0 | `Tinycast/Features/Launcher/Model/CommandID.swift` | `tint` | Added `.searchWeb` to the blue arm | Upstream's icon tint switch is exhaustive; web search shares the tint of the browser fallback |
| v0.17.0 | `Tinycast/App/AppCore+SettingsProcess.swift` | `reloadDefaultsStores()` | Reload the fork's raw-key settings in both roles; only main applies engine effects | Honours both switches without moving them into `AppSettings`, backups, or `settings.json` (D6) |
| v0.17.0 | `Tinycast/Features/Settings/Service/SettingsAction.swift`, `Tinycast/Features/Settings/Service/SettingsProcessController.swift` | `webSearchKeyChanged`, `perform(_:)` | Send and handle a Keychain-change notification containing only a removal flag | Main rechecks Keychain and invalidates its search session on removal; the Exa key never travels over IPC |
| v0.17.0 | `Tinycast/Features/Settings/Service/SettingsAction.swift`, `Tinycast/Features/Settings/Service/SettingsProcessController.swift` | `packageInstallDisabled`, `webSearchDisabled`, `perform(_:)` | Apply switch-off cancellation separately from the raw defaults update | Turning a feature back on immediately cannot erase the off event or let pending work continue |
| L10 | `Tinycast/App/AppCore.swift` | `lookSettings`, `lookCoordinator`, `start()`, AI-enabled observer | Added `lookSettings`, lazy `lookCoordinator` (Codex readiness requiring a ChatGPT account, D37 notice, context, palette/settings hooks), `lookCoordinator.bind(to: palette)`, `lookCoordinator.applyEnabled()`, and AI-enabled visibility sync | `AppCore` owns every long-lived object and wires Look's seam callbacks without exposing `AppCore` to `LookScreen` |
| L10 | `Tinycast/App/AppCore+SettingsProcess.swift` | `reloadDefaultsStores()` | Added `lookCoordinator.reloadSettings()` on main and `lookSettings.reload()` in Settings | Keeps raw `UserDefaults` Look prefs (`lookEnabled`, `lookNoticeAccepted`) synchronized across processes outside `AppSettings`, backups, and `settings.json` (D6, D37) |
| L10 | `Tinycast/Features/AI/Settings/AISettingsView.swift` | `body` | Added `LookSettingsSection()` | Places Look's opt-in switch and Screen Recording settings link in Settings › AI (`LOOK.md` §2.4) |
| L10 | `Tinycast/Features/DeepLinks/Model/DeepLinkConsentPolicy.swift` | `requiresConsent(_:)`, `allowsStandingApproval(_:)`, `needsPrompt(_:input:key:allowedKeys:)` | Added `.look` to the consent-required arm and disallowed standing approval for `.command(.look)` | Prevents another app's link from triggering a capture without per-link consent, and ignores any stored standing approval for Look while keeping other deep links unchanged (T27) |
| L10 | `Tinycast/Features/DeepLinks/UI/DeepLinkCoordinator.swift` | `run(_:input:source:)`, `runAfterConsent(...)`, `askConsent(...)` | Passed `allowsAlwaysAllow: DeepLinkConsentPolicy.allowsStandingApproval(action)`; skipped stored-key bypass and omitted the "Always Allow" button when `allowsAlwaysAllow` is `false` | Look deep links ask every time with only "Run Once" and "Cancel" (default Cancel) and never record or honour a standing grant (T27); other deep links are unchanged |
| L10 | `Tinycast/Features/Launcher/Model/CommandCatalog.swift` | `SettingsTab.ai.ownedCommands` | Added `.look` | Associates the Look command with the AI settings pane |
| L10 | `Tinycast/Features/Launcher/Model/CommandID.swift` | cases, `nameResource`, `sfSymbol`, `tint`, `boostedTerms` | Added `look = "command:look"` ("Look at Screen", `text.viewfinder`, purple tint, `"look"` boost) | Exposes Look as a bindable command without touching `HotKeyAction` switches (D33) |
| L10 | `Tinycast/Features/Launcher/UI/LauncherCoordinator.swift` | `run(_:)` | Added `.look` arm calling `core.lookCoordinator.start()` | Dispatches the Look command from the launcher, hotkeys, and deep links |
| L10 | `Tinycast/Features/Settings/Service/SettingsAction.swift`, `Tinycast/Features/Settings/Service/SettingsProcessController.swift` | `lookDisabled`, `perform(_:)` | Added `.lookDisabled` IPC action calling `core.lookCoordinator.applyEnabled()` | Cancels in-flight Look work and closes Look when turned off in the Settings process |
| L10 | `Tinycast/Palette/PaletteMode.swift` | cases, `systemImage`, `placeholder` | Added `case look` (`text.viewfinder`, `"Write your own action…"`) | Gives Look its own palette screen mode and custom-action prompt |
| L10 | `Tinycast/Palette/PaletteState.swift` | `mode`, `onModeChanged`, `push(mode:)`, `pushCarryingQuery(mode:)` | Fire `onModeChanged` synchronously when `mode` changes; never push `.look` onto `backStack` | Cancels and drops the screenshot on every exit path (Backspace, Tab, global hotkey, Escape) and prevents Back from restoring an empty Look screen |
| L10 | `Tinycast/Palette/PaletteWindowController.swift` | `hide(restoreFocus:)` | Added `core.lookCoordinator.paletteDidHide()` | Cancels in-flight Look tasks and drops the screenshot whenever the palette hides |
| L10 | `Tinycast/Palette/RootPaletteView.swift` | `screen`, Return handler, Escape handler, ⌘L handler | Wired `LookScreen` for `.look`, allowed Return on hidden-search-field screens with rows (Look recovery rows), first-Escape `cancelRunningAct()`, and `⌘L` from the open launcher | Connects Look's screen, recovery actions, act cancellation, and launcher shortcut (D34) |
| L10 | `Tinycast/Resources/Localizable.xcstrings` | 48 new keys, in sorted position | Added all Look UI, notice, error, and settings strings with translations in all eight languages | Satisfies upstream's localization check across all eight shipped languages |
| L10 | `Scripts/run-tests.sh` | fork harness block | Registered `LookCoordinatorTests` compiling Look model/service/coordinator with upstream `PaletteState`, `DeepLinkConsentPolicy`, `ClipboardManager`, and Codex route sources | Verifies coordinator gating, `ActFailure` receipt preservation, all `PaletteState` exit paths, and `.look` deep-link consent without modifying upstream harnesses |
| L10 | `Tinycast.xcodeproj/project.pbxproj` | generated Look groups and sources | Regenerated via `xcodegen generate` to include `LookState`, `LookSettingsStore`, `LookSettingsSection`, `LookCoordinator`, and `LookScreen` | Adds step 10 files to the app target without altering project settings |
| L11 | `Tinycast/Features/Calendar/Model/EventDraft.swift` | properties, `start(from:)`, `durationOptions(including:)`, `label(fixedStart:locale:timeZone:)` | Added optional `fixedStart: Date?`, `location: String?`, and `notes: String?` plus `trimmedLocation`, `trimmedNotes`, custom duration inclusion, and absolute start formatting | Lets Look's `calendar_draft_event` prefill the existing event editor with an absolute start, duration, location, and notes without altering manual relative-offset creation (`LOOK.md` §10) |
| L11 | `Tinycast/Features/Calendar/Service/CalendarStore.swift` | `createEvent(_:now:)` | Copies `draft.trimmedLocation` and `draft.trimmedNotes` onto `EKEvent` when present | Preserves prefilled location and notes when the user confirms Save in the event editor |
| L11 | `Tinycast/Features/Calendar/UI/CalendarCoordinator.swift` | new `canDraftEvent()`, `draftEvent(_:)` | Added availability check and prefilled editor hand-off that opens `.eventEditor` with the supplied `EventDraft` | Separates Calendar readiness checks during Look's act turn from switching the palette to the prefilled event editor on hand-over |
| L11 | `Tinycast/Features/Calendar/UI/EventEditorView.swift` | `startChoice`, `choiceField(...)`, duration options, location/notes rows | Renders `fixedStart` in the Start picker with one-click fallback to relative offsets, includes custom `durationMinutes`, and shows prefilled location and full, untruncated selectable notes read-only | Lets the user inspect every prefilled field before pressing Save without restructuring the editor |
| L11 | `Tinycast/App/AppCore.swift` | `lookCoordinator` | Wired `toolHandlers` (`copyText`, `canDraftCalendarEvent`, `confirmOpenURL` via `DialogController`) and post-turn hand-over callbacks (`openCalendarDraft`, `openMailDraft`, `openURL`, `openMapsDirections`) | Wires all five tier A hand-over tools through `AppCore`, gates `open_url` behind a full-URL confirmation, and defers focus-transferring launches until the Look turn completes |
| L11 | `Tinycast/Windows/Dialog/DialogController.swift` | `present(_:)`, `dialogWidth(for:)`, `dialogHostingView(request:width:)`, `cancelIfShowing(requestID:)` | Added wider 520 pt layout for long messages (>120 chars) with screen-height safety net and `withTaskCancellationHandler` dismissal | Shows full `open_url` URLs without hiding a tail behind a 180 pt scroll box and closes dialogs immediately on turn cancel or deadline |
| L11 | `Tinycast/Windows/Dialog/DialogPanel.swift` | `sendEvent(_:)` | Ignores auto-repeat Return/Enter events (`!event.isARepeat`) on `.confirm` | Prevents a held Return key from repeatedly confirming a dialog without a fresh press |
| L11 | `Tinycast/Windows/Dialog/DialogView.swift` | `maxMessageHeight`, `body` message view | Renders full selectable message text directly and applies a `ScrollView` only when `DialogController` supplies a screen-bounded `maxMessageHeight` | Keeps long `open_url` confirmation URLs fully visible on screen without a 180 pt scroll box hiding the tail |
| L11 | `Tinycast/Resources/Localizable.xcstrings` | 15 new keys, in sorted position | Added tier A receipt labels (including `.notOpened`), `open_url` confirmation title, and `Location` with translations in all eight languages | Satisfies upstream's localization check across all eight shipped languages |
| L11 | `Scripts/run-tests.sh` | fork harness block (`LookTests`, `LookToolServerTests`, `LookCoordinatorTests`) | Added `EventDraft.swift`, `LookState.swift`, and `LookSuggestion.swift` to the corresponding Look harness compile lists | Compiles the tier A receipt model and `EventDraft` hand-over tests without modifying upstream harnesses |
| v0.19.1 | `Scripts/run-tests.sh` | harness registrations, `--index`, full-run dispatch | Kept the fork's standalone harnesses and Node fixture; dispatch upstream's hosted `TinycastTests` through `xcodebuild` in place of the removed upstream harness list. Include `QuickLookPolicy` and the clipboard capture protocol in the three fork harnesses that compile `ClipboardManager`. | Preserves one full-run entry point and focused fork harness runs; does not retain retired upstream harnesses or remove hosted suites' index entries |
| v0.19.1 | `Tests/TinycastTests/HotKeys/HotKeyTests.swift` | `unbindable` | Moved the existing P2.6 expectation for `.searchWeb` to upstream's replacement Swift Testing suite; renamed the expectation to cover all query-driven commands | Maintains hotkey coverage across the test migration without adding a standalone copy |
| v0.19.1 | `Tinycast/App/AppCore.swift` | `lookCoordinator` | Pass a one-argument closure to Look's `copyText` handler; make the same adjustment in the fork-owned `LookTurns` and `LookCoordinator` defaults | Upstream added a defaulted pasteboard argument to `Paster.copyPlainText`; Look still copies plain text to the same general pasteboard (D40) |
| v0.19.1 | `Tinycast/Features/TextInjection/Service/TextInjector.swift` | `PasteboardCaptureControlling` | Move the unchanged protocol into `PasteboardCaptureControlling.swift` in the same folder | Fork harnesses can compile the shipped clipboard manager against its real conformance without compiling the full text injector or duplicating the protocol |

The v0.19.1 window-controller resolution preserves the existing Look dismissal hook next to
upstream's new Quick Look dismissal; it does not add another fork line to that seam.

`Tinycast.xcodeproj/project.pbxproj` is regenerated from `project.yml` by `xcodegen generate` and is
never edited by hand.

## Phase L step 12 closeout

No existing upstream files changed in step 12. The new Look feature document and the
offline guard cases in the fork-owned `LookTurnsTests` and `LookToolServerTests` do not add app seams.
See [LOOK §14](LOOK.md#14-seam-budget) for the measured upstream footprint through step 11:
the original seam budget was missed and not refactored in step 12.

## Phase L step 13

One existing upstream file changed: `Tinycast/App/AppCore.swift` (`lookCoordinator`) gained the
`lookReminders` writer and four `toolHandlers` (`confirmChange` via `DialogController`,
`createCalendarEvent` via `CalendarStore.createEvent`, `requestReminderAccess`, `createReminder`),
about 16 lines, with no restructuring. `Scripts/run-tests.sh` compiles the new
`LookConfirmation.swift` into the Look harness source list. `Localizable.xcstrings` gained 16 strings.
`calendar_read` (owner's decision, 2026-11-30: "Titles and times") added one more handler in
`AppCore.swift` (`readCalendarEvents`, six lines), a 12-line additive `events(from:to:)` on the
upstream `Tinycast/Features/Calendar/Service/CalendarStore.swift`, the fork-owned
`LookCalendarReading.swift` and 17 more strings.
The dialog gained read-only detail rows, additively: a `details` case on `DialogAccessory` and
`hasControl` in `DialogRequest.swift`, a `confirm(title:caption:details:…)` and a width case in
`DialogController.swift`, a read gate that holds ↵ and the confirm button while scrolling `details` rows are unread
(`DialogController.swift`, `DialogView.swift`; other accessories never set it), and the new fork-owned
`Tinycast/Windows/Dialog/DialogDetailRows.swift`. The Reminders permission text in `Info.plist` and
`InfoPlist.xcstrings` now also names Look.
Everything else is in fork-owned files under `Tinycast/Features/Look/` and `Tests/Look*`.

## Merges

Each upstream merge, with what conflicted and how long it took (routine step 7). Details are in
`BASELINE.md`.

| Date | Upstream | Kept | Conflicts | Time |
| --- | --- | --- | --- | --- |
| 2026-11-13 | `upstream/main` `ede02bf3` (Phase 0 trial) | No | None | Seconds |
| 2026-11-13 | `v0.12.11`, the newest stable tag (Phase 1 step 9) | Nothing to merge | None: already an ancestor | 0 |
| 2026-11-13 | `upstream/main` `6fa8ba12`, eight commits (Phase 1 step 9 trial) | No | `project.pbxproj` only, resolved by the routine | About a minute |
| 2026-11-30 | `v0.17.0` (`c2690533`), PR #19 | Yes (`2241daa5`) | See [PR #19](https://github.com/GuySabban/tinycast/pull/19) | Not remeasured; already merged for step 12 |
| 2026-12-06 | `v0.19.1` (`01d99266`) | Trial; not landed | `Scripts/run-tests.sh` and `Tests/HotKeyTests.swift` followed the Swift Testing migration; regenerated `project.pbxproj`; kept both dismissal hooks in `PaletteWindowController.swift` | About 10 min including VM validation |

At the next stable tag, upstream's move to `com.abueammar.tinycast` arrives. The Task 2
`AppIndex` note above then needs rewording, since `ownBundlePrefix` will match the Dev build's new
id. The fork must also never build or ship `TinycastHandoff`, which carries `com.tinycast.app`.

## Upstream doc errata

Upstream docs the fork knows are wrong. They are left unedited to keep merges clean.

- **`docs/signing.md` section 1:** with OpenSSL 3 or later (Homebrew installs 4.x), `security import`
  rejects the `.p12` with "MAC verification failed during PKCS12 import". Add `-legacy` to the
  `openssl pkcs12 -export` line. The owner's key is backed up in `~/Signing/`: the legacy-format
  `launcher-signing-legacy.p12` is the one to import. See `BASELINE.md`.

## Upstream docs the fork's behaviour contradicts

Upstream made the shell fallback ungated on purpose: in its view Custom Commands governs a library of
saved commands, not a line someone types deliberately, and the fallback's own checkbox is its switch.
The fork reverses that for risk R2. These upstream passages now describe upstream, not the fork, and
are left unedited:

- `docs/features/launcher.md`, the fallback table: the Run Shell Command row says it is available
  "always". In the fork it needs Custom Commands on.
- `docs/features/launcher.md`, "Run Shell Command carries its own switch, not the custom-command
  library's": in the fork it carries both, and it asks before every run.
- `docs/features/custom-commands.md`, "The ad-hoc run": "It is not gated on `customCommandsEnabled`".
  In the fork it is, and `runShellCommand` confirms first.
- `docs/features/launcher.md`, the fallback table, lists four built-in fallbacks. The fork adds a
  fifth, Search the Web, available when web search is on and a key is stored. See
  `docs/features/web-search.md`.

`Tinycast/Platform/KeychainSecretStore.swift` says every Keychain scope the app stores under is named
in that file. The fork leaves the file unedited and creates one more scope in its own code:

- `web-search-keys`: `WebSearchSettingsStore.keychain`, holding the Exa key (P2.4). A Keychain audit
  or a merge that renames scopes must look there as well as in the Platform file.
