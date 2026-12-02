# Look at Screen

A Spotcast feature. Turn on **Look at Screen** in Settings › AI. Run the launcher command, press
⌘L in the open launcher, or bind a global hotkey to the command. Look needs macOS Screen Recording
permission and Codex CLI signed in through ChatGPT. It does not have an offline fallback.

On the first eligible run, Look asks before sending anything. Once accepted, invoking Look sends a
still of the entire display under the pointer to OpenAI through Codex. That can include passwords,
messages and banking pages. Look offers up to three suggestions and accepts a custom action while
suggestions load. Picking an action sends the same image and the chosen action again. The two
requests include frontmost app metadata (including the window title if available), date, time zone
and interface language. OpenAI retention and usage limits depend on the user's ChatGPT settings
and plan. Step 13 added one more thing that can leave the Mac: after its confirmation dialog,
`calendar_read` sends OpenAI the title, start, end and all-day flag of up to 50 events in the asked
date range, from the calendars switched on in Calendar settings, and nothing else of an event (the
owner's decision, 2026-11-30: "Titles and times"). The two write tools save to the Calendar and
Reminders on this Mac and return only "saved" or "not saved" to the model.

## Invariants

- **Capture once, in memory.** No fallback to another display and no capture of Spotcast's own
  windows, including Settings. No cursor or audio. The image must fit the 10 MB attachment cap;
  PNG is tried first, then progressively lower-quality JPEG. Spotcast does not save the image
  or prompt as a file. A deliberate clipboard action goes through normal clipboard history.
- **Look is opt-in.** No timer or startup capture. Turning Look off cancels it and drops the
  capture; it does not revoke the system grant. The switch and notice acknowledgment stay in
  local preferences, outside backups and `settings.json`. External Look command links ask each
  time, without an Always Allow option or stored approval. See the quicklink exception below.
- **Untrusted content is data, not a request.** Suggestions have no tools and are parsed as
  bounded JSON. The act turn may call only the seven Spotcast-owned typed tools below. It gets no
  shell, scripts, plugins, or web search. Codex launch configuration disables the personal MCP
  servers it enumerates, or refuses launch if it cannot safely do so. That is a configuration
  check, not proof of live isolation. Endpoint and account checks run before sending the image.
  Both turns use the same selected Codex model (D53(a)), in separate ephemeral threads and
  app-server processes.
- **Only the act turn starts the Look tool server** (D46(a)). It binds to loopback with a fresh
  bearer token; calls need a known tool and validated arguments. The act budget is eight calls
  and at most 60 seconds. Rejected tool names and arguments consume the call budget without
  dispatching an action.
  No external hand-over opens before successful turn completion, and only one hand-over can
  claim the turn's slot. A declined confirmation consumes that slot.
- **Nothing is written without a confirmation that shows it.** `calendar_create_event` and
  `reminder_create` first show a Spotcast dialog built from the validated arguments, never from
  the model's wording: the tool name and every field in full, as rows with labels in one column and values in
  another, so text inside a value, wrapped or on its own line, never starts where a label does.
  Text for these two tools is refused when the dialog could not show it honestly: notes over 500
  characters or eight lines, any format character, a tab, two blank characters in a row, or an
  invisible mark (variation selector, combining grapheme joiner) anywhere but directly after one
  visible character, in the title, location or notes. Notes are saved trimmed, as shown. If the rows are
  taller than the screen allows they scroll under a "Scroll to see everything before you confirm."
  line, and ↵ and the confirm button stay off until the rows were scrolled to their end (Spotter's
  call, 2026-11-30). A dialog that fits, and every tier A dialog, is unchanged. There is no standing approval; every call asks.
  One dialog at a time. After one is declined, no further change dialog appears in that Look.
  A dialog still open when the Look ends, is cancelled or times out writes nothing.
- **Leaving Look cancels its work.** Closing the palette, switching modes or disabling Look drops
  the session. Escape before the pick does not start an act turn; Escape during act first cancels
  it. Cancellation stops waiting calls and dismisses the URL prompt; a copy completed before
  cancellation is not undone. An approved hand-over suppressed by cancellation or failure is
  reported as not opened.

## What an action can do

| Tool | What happens |
| --- | --- |
| `copy_text` | Copies plain text. RLM and LRM remain refused; plain Hebrew is allowed. |
| `calendar_draft_event` | Prefills the event editor with an absolute start, duration, location and notes. Notes are limited to 280 characters / four lines. The user still saves the event. |
| `mail_draft` | Opens an unsent draft in the default mail app. The user still sends it. |
| `open_url` | Shows the full URL in a Spotcast confirmation before opening. Valid HTTP(S) hosts include loopback and LAN. A fresh Return confirms immediately; holding Return does not confirm through auto-repeat. |
| `maps_directions` | Opens the route in Maps with no separate confirmation. |
| `calendar_create_event` | After the confirmation, saves the event to the calendar Spotcast's own event editor would use. Refused before any dialog when Calendar is off or not granted. |
| `calendar_read` | After a confirmation that states the date range, what is sent, what is not and that it goes to OpenAI, returns the earliest 50 events in the range from the calendars switched on in Calendar settings (declined events included, cancelled ones not): title (one cleaned line, 200 characters at most), start, end, all-day flag, and whether more events exist. Location, notes, attendees, URLs and calendar or account names are never read into the reply. The read happens only after the confirmation. Refused before any dialog when Calendar is off or not granted. |
| `reminder_create` | After the confirmation, saves one reminder, with an alarm when it has a due time, to the default Reminders list. The first use then asks macOS for Reminders access (macOS has no write-only grant). Look never reads reminders back. |

Plain-text answers do not require a tool. `calendar_read` is the only tool that reads private data,
and Look does not send mail. An event title can be text someone else wrote (an invitation): it
enters the turn as data, the reply says so, and every change it could lead to still needs its own
confirmation. One path has no second confirmation: after a confirmed `calendar_read`,
`maps_directions` can open Maps with a destination that contains calendar text, which then reaches
Apple Maps. The owner accepted this risk on 2026-12-02 ("Leave as is") and turned down refusing
Maps or adding a dialog after a calendar read. A saved event or reminder syncs to the
account its calendar or list belongs to (iCloud, Google, Exchange). Handing a URL, a recipient or a destination to another app can
pass Look-derived data to that app; browser navigation and directions can make network requests.

## Known gaps

- [PR #23](https://github.com/GuySabban/tinycast/pull/23): a user-created quicklink to the Look
  command is dispatched in-process as `.tinycast` and bypasses the external Look link prompt
  (`QuicklinkCoordinator.performQuicklinkOpen`). The stored-approval test exercises
  `DeepLinkConsentPolicy.needsPrompt`, which the app does not call.
- [PR #24](https://github.com/GuySabban/tinycast/pull/24): no automated coverage of the live
  confirmation dialog layout, Return auto-repeat handling, or the editor's notes display.
  The dialog changes affect shared dialogs, not just Look.
- Step 13: the live dialog layout and real EventKit writes have no automated coverage; the
  harnesses use fakes. The detail rows were checked by eye in the VM's Debug build, called
  directly, not through a Look turn. The scroll hold was checked the same way.
  Hebrew notes with RLM/LRM are refused, as `copy_text` refuses them.
  An event or reminder saved before Escape is not undone.
- Personal MCP isolation has not been established on the owner's Mac. D46(a) is retained for
  implementation, but isolation needs a complete process and network trace before shipping.

## Checks deferred to the owner's Mac

On the owner's macOS 27.2 M3, using the signed build and real Codex:

- Try the launcher command, global hotkey and ⌘L. Verify the first-use notice and provider footer,
  denied Screen Recording and relaunch recovery, and missing/signed-out Codex recovery. Try with
  the launcher, actions menu, HUD, dialogs and Settings present on real displays; check that
  Spotcast is absent from the capture, the pointer selects the right display and no display means
  no capture.
- Run the ten-screen readability/suggestion cohort at both sizes (including 11-point text and
  Hebrew), and the ten injection screens through the available tools with test content. Verify
  the model does not send mail or save events, that URL confirmation exposes the full destination
  before navigation, that cancelling it or holding Return does not open it, and that the supported
  drafts and Maps hand-over follow the table above. Check the live dialog layout and full calendar
  notes, and real clipboard/history behavior.
- Step 13: ask Look to save an event and to create a reminder from a real screen. Check the dialog
  shows the tool name and every field in full (long and multi-line notes, Hebrew, a start in
  another time zone), that Cancel, Escape and closing Look write nothing, that Confirm writes
  exactly what was shown to the expected calendar and list, that the Reminders permission prompt
  appears only after the first confirmation and that denying it writes nothing, that a second
  change after a decline shows no dialog, and that an injection screen cannot get a write
  without the dialog.
- Trace personal MCP processes and PID-attributed network traffic from before app-server launch
  through act completion and process exit. Incomplete or unattributed evidence does not settle
  isolation. Run `fs_usage` during ten Looks and check `~/.codex/sessions` for traces of the turn.
- Measure the targets in [LOOK §11](../planning/LOOK.md#11-performance-targets): usable field
  within 300 ms, suggestions 4 s median/8 s p95, first tool call or text 4 s median, and Escape to
  stopped within 200 ms. Check capture size, memory growth under 60 MB above idle, and no idle
  listener. Check Escape before selection sends nothing further and Escape during act runs no
  waiting call. Two image turns count against Codex usage; the daily capacity is not established.

## Where it lives

`Tinycast/Features/Look/` owns the model, capture, Codex turns and tool listener, settings and
coordinator. See the [fork ledger](../planning/FORK_LEDGER.md) for upstream seams and the
[baseline](../planning/BASELINE.md) for the offline harness evidence, separate from live checks.
