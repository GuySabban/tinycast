import Foundation
import Network
import Synchronization

@main
@MainActor
struct LookToolServerTests {
    private static var failures = 0

    static func main() async throws {
        try await servesTierAToolsWithTheTurnToken()
        try await refusesValidCallsOutsideTheAllowlist()
        try await openURLRequiresConfirmationAndRespectsCancellation()
        try await tierBChangesWaitForTheDialog()
        try await calendarReadSendsOnlyAfterTheDialog()
        try await tierBDeclineAndTurnEndWriteNothing()
        try await elapsedDeadlineRefusesCopy()
        try await idleAndClosedConnectionsCannotDispatch()
        if failures > 0 { exit(1) }
        print("LookToolServerTests passed")
    }

    private static func servesTierAToolsWithTheTurnToken() async throws {
        var copies: [String] = []
        var calendarAvailable = false
        let server = LookToolServer(
            deadline: .now.advanced(by: .seconds(10)),
            handlers: .init(
                copyText: { copies.append($0); return true },
                canDraftCalendarEvent: { calendarAvailable },
                confirmOpenURL: { _ in false }))
        let next = LookToolServer(
            deadline: .now.advanced(by: .seconds(10)),
            handlers: .init(copyText: { _ in false }))
        defer { server.stop(); next.stop() }
        let transport = try await server.start().transport
        let nextTransport = try await next.start().transport
        guard case .url(let url, _, let token) = transport,
            case .url(_, _, let nextToken) = nextTransport
        else { fatalError("Expected URL transport") }
        expect(URL(string: url)?.host == "127.0.0.1", "IPv4 loopback endpoint")
        expect(token != nextToken, "Randomness per turn")
        expect(!server.consents(to: .init(handle: "look", tool: "copy_text")), "Not approved before the turn starts")
        server.arm()
        for tool in LookTool.tierATools {
            expect(server.consents(to: .init(handle: "look", tool: tool.rawValue)), "Tier A \(tool.rawValue) approved")
        }
        expect(!server.consents(to: .init(handle: "other", tool: "copy_text")), "Wrong server refused")
        expect(!server.consents(to: .init(handle: "look", tool: "mail_send")), "Tier B tool refused")
        for tool in LookTool.tierBTools {
            expect(server.consents(to: .init(handle: "look", tool: tool.rawValue)), "Tier B \(tool.rawValue) offered")
        }
        expect(!server.consents(to: .init(handle: "look", tool: "calendar_change_event")), "Later tier B refused")

        let client = Client(url: URL(string: url)!, token: token)
        defer { client.session.invalidateAndCancel() }
        if let address = nonLoopbackIPv4Address() {
            var endpoint = URLComponents(string: url)!
            endpoint.host = address
            let nonLoopback = Client(url: endpoint.url!, token: "")
            defer { nonLoopback.session.invalidateAndCancel() }
            let reply = try? await nonLoopback.request(Self.rpc("ping"))
            expect(reply == nil, "Listener cannot be reached at the VM's non-loopback address")
        } else {
            print("Non-loopback connectivity check skipped: no non-loopback IPv4 address")
        }
        let copy = Self.call("copy_text", arguments: "{\"text\":\"hello\"}")
        let noToken = try await client.request(copy, authorization: "")
        let wrongToken = try await client.request(copy, authorization: nextToken)
        let origin = try await client.request(copy, origin: "http://localhost")
        expect(noToken.status == 403 && wrongToken.status == 403 && origin.status == 403, "Authentication and origin gate")
        expect(copies.isEmpty, "Unauthenticated calls cannot run")

        let initialized = try await client.request(Self.rpc("initialize", params: #"{"protocolVersion":"2025-06-18"}"#))
        expect(initialized.result?["protocolVersion"] == .string("2025-06-18"), "MCP initialization")
        let list = try await client.request(Self.rpc("tools/list"))
        let advertised = list.result?["tools"]?.arrayValue ?? []
        let names = advertised.compactMap { $0.objectValue?["name"]?.stringValue }
        expect(
            names == [
                "copy_text", "calendar_draft_event", "mail_draft", "open_url", "maps_directions",
                "calendar_read", "calendar_create_event", "reminder_create",
            ], "Exactly the step 13 tools are advertised: \(names)")
        let onlyTool = advertised.first?.objectValue
        expect(onlyTool?["inputSchema"] == LookTool.copyText.inputSchema, "Reuses the validated schema")
        expect(onlyTool?["annotations"]?.objectValue?["readOnlyHint"] == .bool(false), "Not declared read-only")

        let wrongTool = try await client.request(Self.call("mail_send", arguments: "{}"))
        let badArgs = try await client.request(Self.call("copy_text", arguments: #"{"text":"hi","extra":0}"#))
        let bidi = try await client.request(Self.call("copy_text", arguments: #"{"text":"שלום\u200F"}"#))
        expect(wrongTool.isError && badArgs.isError && bidi.isError, "Tier B tool, extra field and RLM refused")
        expect(copies.isEmpty, "Invalid calls do not reach the pasteboard sink")

        let text = "שלום / 👩\u{200D}💻 / می\u{200C}خواهم"
        let unicode = try await client.request(Self.call("copy_text", arguments: #"{"text":"\#(text)"}"#))
        expect(!unicode.isError && copies == [text], "Preserves Hebrew, ZWJ emoji and Persian ZWNJ")

        let calUnavailable = try await client.request(Self.call(
            "calendar_draft_event",
            arguments: #"{"title":"Standup","start":"2026-12-01T10:00:00Z"}"#))
        expect(calUnavailable.isError, "calendar_draft_event errors when calendar is unavailable")

        calendarAvailable = true
        let cal = try await client.request(Self.call(
            "calendar_draft_event",
            arguments: #"{"title":"Standup","start":"2026-12-01T10:00:00Z","duration_minutes":45,"location":"HQ"}"#))
        expect(!cal.isError, "calendar_draft_event succeeds when calendar is available")

        // A second hand-over in the same turn is refused so earlier drafts are never silently dropped.
        let secondCal = try await client.request(Self.call(
            "calendar_draft_event",
            arguments: #"{"title":"Second","start":"2026-12-01T11:00:00Z"}"#))
        let secondHandOver = try await client.request(Self.call(
            "mail_draft",
            arguments: #"{"to":["dana@example.com"],"subject":"Hello","body":"Line 1"}"#))
        expect(secondCal.isError && secondHandOver.isError, "Second hand-over in same turn is refused")
        expect(server.receipts.filter(\.handsOverToAnotherWindow).count == 1, "Only the first hand-over is recorded")

        // 8 calls used (3 invalid + 1 copy + 1 unavailable cal + 1 cal + 2 refused hand-overs); 9th is refused.
        let excess = try await client.request(copy)
        expect(excess.isError && copies.count == 1, "Ninth call is refused before copy")
        server.stop()
        expect(!server.consents(to: .init(handle: "look", tool: "copy_text")), "No approval after stop")
        let stopped = try? await client.request(copy)
        expect(stopped == nil && copies.count == 1, "Stopped listener does not dispatch")
    }

    private static func refusesValidCallsOutsideTheAllowlist() async throws {
        var copies: [String] = []
        let server = LookToolServer(
            deadline: .now.advanced(by: .seconds(10)),
            allowedTools: [.openURL],
            handlers: .init(copyText: { copies.append($0); return true }))
        defer { server.stop() }
        guard case .url(let url, _, let token) = try await server.start().transport else {
            fatalError("Expected URL transport")
        }
        server.arm()
        let client = Client(url: URL(string: url)!, token: token)
        defer { client.session.invalidateAndCancel() }

        let reply = try await client.request(Self.call("copy_text", arguments: #"{"text":"Valid copy"}"#))
        expect(reply.isError && copies.isEmpty && server.receipts.isEmpty,
               "Valid copy_text outside the allowlist cannot dispatch")
    }

    private static func connect(_ server: LookToolServer) async throws -> Client {
        guard case .url(let url, _, let token) = try await server.start().transport else {
            fatalError("Expected URL transport")
        }
        server.arm()
        return Client(url: URL(string: url)!, token: token)
    }

    private static func tierBChangesWaitForTheDialog() async throws {
        var shown: [LookConfirmation] = []
        var events: [String] = []
        var reminders: [String] = []
        var log: [String] = []
        var calendarOn = false
        var remindersGranted = false
        let server = LookToolServer(
            deadline: .now.advanced(by: .seconds(10)),
            handlers: .init(
                copyText: { _ in true },
                canDraftCalendarEvent: { calendarOn },
                confirmChange: { shown.append($0); log.append("dialog"); return true },
                createCalendarEvent: { title, start, minutes, location, notes in
                    log.append("write")
                    events.append("\(title)|\(start.timeIntervalSince1970)|\(minutes)|\(location ?? "-")|\(notes ?? "-")")
                    return true
                },
                requestReminderAccess: { log.append("access"); return remindersGranted },
                createReminder: { title, due, notes in
                    log.append("write")
                    reminders.append("\(title)|\(due?.timeIntervalSince1970 ?? 0)|\(notes ?? "-")")
                    return true
                }))
        defer { server.stop() }
        let client = try await connect(server)
        defer { client.session.invalidateAndCancel() }
        let event = #"{"title":"Dentist","start":"2026-12-03T10:00:00+02:00","duration_minutes":45,"#
            + #""location":"Clinic","notes":"Bring forms"}"#

        let off = try await client.request(Self.call("calendar_create_event", arguments: event))
        expect(off.isError && shown.isEmpty && events.isEmpty && server.receipts.isEmpty,
               "Calendar off: no dialog, nothing written")

        calendarOn = true
        let bad = try await client.request(Self.call(
            "calendar_create_event",
            arguments: #"{"title":"Dentist","start":"2026-12-03T10:00:00+02:00","attendees":["x@example.com"]}"#))
        expect(bad.isError && shown.isEmpty, "Unknown argument refused before any dialog")

        let saved = try await client.request(Self.call("calendar_create_event", arguments: event))
        let start = Date(timeIntervalSince1970: 1_796_284_800)
        expect(!saved.isError && log == ["dialog", "write"], "Dialog comes before the calendar write: \(log)")
        expect(events == ["Dentist|1796284800.0|45|Clinic|Bring forms"], "The write gets the validated arguments: \(events)")
        expect(
            shown.last
                == LookConfirmation(
                    .calendarCreateEvent(
                        title: "Dentist", start: start, durationMinutes: 45, location: "Clinic",
                        notes: "Bring forms")),
            "The dialog shows the same arguments the write uses")
        expect(
            server.receipts.last?.kind
                == .calendarCreateEvent(
                    title: "Dentist", start: start, durationMinutes: 45, location: "Clinic",
                    notes: "Bring forms") && server.receipts.last?.outcome == .succeeded
                && server.receipts.last?.handsOverToAnotherWindow == false,
            "Saved event recorded, not as a hand-over")

        log = []
        let reminder = #"{"title":"Call Dana","due":"2026-12-04T09:00:00+02:00","notes":"About the invoice"}"#
        let denied = try await client.request(Self.call("reminder_create", arguments: reminder))
        expect(denied.isError && log == ["dialog", "access"] && reminders.isEmpty, "No Reminders access: nothing written: \(log)")
        expect(server.receipts.last?.outcome == .failed, "Refused access recorded as failed")

        remindersGranted = true
        log = []
        let created = try await client.request(Self.call("reminder_create", arguments: reminder))
        expect(!created.isError && log == ["dialog", "access", "write"], "Each call asks again, then writes: \(log)")
        expect(reminders == ["Call Dana|1796367600.0|About the invoice"], "Reminder gets the validated arguments: \(reminders)")
        expect(shown.count == 3 && shown.last?.tool == .reminderCreate, "Three dialogs for three confirmed calls")
        expect(server.receipts.last?.outcome == .succeeded, "Created reminder recorded")
    }

    private static func calendarReadSendsOnlyAfterTheDialog() async throws {
        let range = #"{"start":"2026-12-01T10:00:00Z","end":"2026-12-02T10:00:00Z"}"#
        var shown: [LookConfirmation] = []
        var reads: [ClosedRange<Date>] = []
        var calendarOn = false
        var approves = true
        var found: [LookCalendarEvent]? = (0..<52).map {
            LookCalendarEvent(
                title: "Standup \($0)", start: Date(timeIntervalSince1970: 1_796_290_000 + Double($0) * 60),
                end: Date(timeIntervalSince1970: 1_796_291_000 + Double($0) * 60), isAllDay: false)
        }
        var release: (() -> Void)?
        func handlers() -> LookToolServer.Handlers {
            .init(
                copyText: { _ in true },
                canDraftCalendarEvent: { calendarOn },
                confirmChange: {
                    shown.append($0)
                    release?()
                    return approves
                },
                readCalendarEvents: { from, to in
                    reads.append(from...to)
                    return found
                })
        }
        func sentText(_ response: Client.Response) -> String {
            guard case .array(let content)? = response.result?["content"], case .object(let first)? = content.first,
                case .string(let text)? = first["text"]
            else { return "" }
            return text
        }

        let server = LookToolServer(deadline: .now.advanced(by: .seconds(10)), handlers: handlers())
        let client = try await connect(server)
        defer { server.stop(); client.session.invalidateAndCancel() }
        let off = try await client.request(Self.call("calendar_read", arguments: range))
        expect(off.isError && shown.isEmpty && reads.isEmpty && server.receipts.isEmpty,
               "Calendar off: calendar_read shows no dialog and reads nothing")
        let extra = try await client.request(Self.call(
            "calendar_read", arguments: #"{"start":"2026-12-01T10:00:00Z","end":"2026-12-02T10:00:00Z","fields":"notes"}"#))
        expect(extra.isError && shown.isEmpty && reads.isEmpty, "calendar_read cannot ask for more fields")

        calendarOn = true
        let sent = try await client.request(Self.call("calendar_read", arguments: range))
        let text = sentText(sent)
        expect(!sent.isError && shown.map(\.tool) == [.calendarRead] && reads.count == 1,
               "calendar_read reads once, after the dialog")
        expect(reads.first?.lowerBound == Date(timeIntervalSince1970: 1_796_119_200)
               && reads.first?.upperBound == Date(timeIntervalSince1970: 1_796_205_600),
               "calendar_read reads exactly the range the dialog showed")
        expect(text.contains("Standup 49") && !text.contains("Standup 50") && text.contains(#""more_events_not_shown":true"#),
               "calendar_read returns at most 50 events and says more exist")
        let receipt = server.receipts.last
        expect(server.receipts.count == 1 && receipt?.outcome == .succeeded
               && receipt?.kind == .calendarRead(
                   start: Date(timeIntervalSince1970: 1_796_119_200),
                   end: Date(timeIntervalSince1970: 1_796_205_600), sent: 50),
               "calendar_read leaves a receipt with the number sent")

        found = nil
        let failed = try await client.request(Self.call("calendar_read", arguments: range))
        expect(failed.isError && server.receipts.last?.outcome == .failed
               && sentText(failed) == "The calendar could not be read.",
               "A calendar that cannot be read sends nothing")
        found = []

        release = { calendarOn = false }
        let turnedOff = try await client.request(Self.call("calendar_read", arguments: range))
        expect(turnedOff.isError && reads.count == 2, "Calendar switched off while the dialog was open: nothing read")
        release = nil
        calendarOn = true

        approves = false
        let before = reads.count
        let declined = try await client.request(Self.call("calendar_read", arguments: range))
        expect(declined.isError && reads.count == before && server.receipts.last?.outcome == .declined
               && !sentText(declined).contains("events"),
               "A declined calendar_read reads nothing and returns no event")
        approves = true
        let dialogs = shown.count
        let again = try await client.request(Self.call("calendar_read", arguments: range))
        expect(again.isError && shown.count == dialogs && reads.count == before,
               "After a decline calendar_read does not ask again")

        let ending = LookToolServer(deadline: .now.advanced(by: .seconds(10)), handlers: handlers())
        let endingClient = try await connect(ending)
        defer { ending.stop(); endingClient.session.invalidateAndCancel() }
        release = { ending.stop() }
        let stopped = try? await endingClient.request(Self.call("calendar_read", arguments: range))
        expect((stopped?.isError ?? true) && reads.count == before && ending.receipts.isEmpty
               && !(stopped.map(sentText)?.contains("events") ?? false),
               "A turn that ends while the dialog is open reads and sends nothing")
        release = nil
    }

    private static func tierBDeclineAndTurnEndWriteNothing() async throws {
        var asked = 0
        var writes = 0
        let declining = LookToolServer(
            deadline: .now.advanced(by: .seconds(10)),
            handlers: .init(
                copyText: { _ in true },
                canDraftCalendarEvent: { true },
                confirmChange: { _ in asked += 1; return false },
                createCalendarEvent: { _, _, _, _, _ in writes += 1; return true },
                requestReminderAccess: { true },
                createReminder: { _, _, _ in writes += 1; return true }))
        defer { declining.stop() }
        let client = try await connect(declining)
        defer { client.session.invalidateAndCancel() }
        let reminder = #"{"title":"Call Dana"}"#
        let declined = try await client.request(Self.call("reminder_create", arguments: reminder))
        expect(declined.isError && asked == 1 && writes == 0, "Declined reminder writes nothing")
        expect(declining.receipts.last?.outcome == .declined, "Decline recorded")
        let again = try await client.request(Self.call("reminder_create", arguments: reminder))
        let other = try await client.request(Self.call(
            "calendar_create_event", arguments: #"{"title":"Dentist","start":"2026-12-03T10:00:00+02:00"}"#))
        expect(again.isError && other.isError && asked == 1 && writes == 0,
               "A decline stops further tier B dialogs in the same turn")

        // The default handlers decline, so a server built without a dialog can never write.
        var silentWrites = 0
        let silent = LookToolServer(
            deadline: .now.advanced(by: .seconds(10)),
            handlers: .init(
                copyText: { _ in true },
                requestReminderAccess: { true },
                createReminder: { _, _, _ in silentWrites += 1; return true }))
        defer { silent.stop() }
        let silentClient = try await connect(silent)
        defer { silentClient.session.invalidateAndCancel() }
        let unasked = try await silentClient.request(Self.call("reminder_create", arguments: reminder))
        expect(unasked.isError && silentWrites == 0, "No dialog handler means no write")

        // The turn ending while the dialog is open dismisses it and the approval that follows is void.
        var lateWrites = 0
        let (opened, openedSignal) = AsyncStream<Void>.makeStream()
        let stopping = LookToolServer(
            deadline: .now.advanced(by: .seconds(10)),
            handlers: .init(
                copyText: { _ in true },
                confirmChange: { _ in
                    openedSignal.yield()
                    try? await Task.sleep(for: .seconds(5))
                    return true
                },
                requestReminderAccess: { true },
                createReminder: { _, _, _ in lateWrites += 1; return true }))
        let stoppingClient = try await connect(stopping)
        defer { stoppingClient.session.invalidateAndCancel() }
        async let pending = try? stoppingClient.request(Self.call("reminder_create", arguments: reminder))
        for await _ in opened { break }
        stopping.stop()
        let late = await pending
        expect((late?.isError ?? true) && lateWrites == 0, "Approval after the turn ended writes nothing")
        expect(stopping.receipts.isEmpty, "Nothing recorded for a dialog the turn end dismissed")

        func server(_ handlers: LookToolServer.Handlers, deadline: Duration = .seconds(10)) async throws
            -> (LookToolServer, Client)
        {
            let server = LookToolServer(deadline: .now.advanced(by: deadline), handlers: handlers)
            return (server, try await connect(server))
        }
        let event = #"{"title":"Dentist","start":"2026-12-03T10:00:00+02:00"}"#

        // Each guard below is the only thing standing between its case and a write or a prompt.
        var endedDuringDialog: LookToolServer?
        var accessAsked = 0
        var guardedWrites = 0
        let (afterDialog, afterDialogClient) = try await server(.init(
            copyText: { _ in true },
            confirmChange: { _ in endedDuringDialog?.cancelDispatch(); return true },
            requestReminderAccess: { accessAsked += 1; return true },
            createReminder: { _, _, _ in guardedWrites += 1; return true }))
        endedDuringDialog = afterDialog
        defer { afterDialog.stop(); afterDialogClient.session.invalidateAndCancel() }
        let endedOne = try? await afterDialogClient.request(Self.call("reminder_create", arguments: reminder))
        expect((endedOne?.isError ?? true) && accessAsked == 0 && guardedWrites == 0 && afterDialog.receipts.isEmpty,
               "A turn that ended during the dialog never reaches the Reminders prompt")

        var endedDuringPrompt: LookToolServer?
        let (afterPrompt, afterPromptClient) = try await server(.init(
            copyText: { _ in true },
            confirmChange: { _ in true },
            requestReminderAccess: { endedDuringPrompt?.cancelDispatch(); return false },
            createReminder: { _, _, _ in guardedWrites += 1; return true }))
        endedDuringPrompt = afterPrompt
        defer { afterPrompt.stop(); afterPromptClient.session.invalidateAndCancel() }
        let endedTwo = try? await afterPromptClient.request(Self.call("reminder_create", arguments: reminder))
        expect((endedTwo?.isError ?? true) && guardedWrites == 0 && afterPrompt.receipts.isEmpty,
               "A turn that ended during the Reminders prompt writes and records nothing")

        var calendarOn = true
        let (switchedOff, switchedOffClient) = try await server(.init(
            copyText: { _ in true },
            canDraftCalendarEvent: { calendarOn },
            confirmChange: { _ in calendarOn = false; return true },
            createCalendarEvent: { _, _, _, _, _ in guardedWrites += 1; return true }))
        defer { switchedOff.stop(); switchedOffClient.session.invalidateAndCancel() }
        let offAtWrite = try await switchedOffClient.request(Self.call("calendar_create_event", arguments: event))
        expect(offAtWrite.isError && guardedWrites == 0 && switchedOff.receipts.last?.outcome == .failed,
               "Calendar switched off while the dialog was open means no write")

        var dialogs = 0
        let (firstOpen, firstOpenSignal) = AsyncStream<Void>.makeStream()
        let (release, releaseSignal) = AsyncStream<Void>.makeStream()
        let (busy, busyClient) = try await server(.init(
            copyText: { _ in true },
            canDraftCalendarEvent: { true },
            confirmChange: { _ in
                dialogs += 1
                guard dialogs == 1 else { return false }
                firstOpenSignal.yield()
                for await _ in release { break }
                return true
            },
            createCalendarEvent: { _, _, _, _, _ in guardedWrites += 1; return true },
            requestReminderAccess: { true },
            createReminder: { _, _, _ in guardedWrites += 1; return true }))
        defer { busy.stop(); busyClient.session.invalidateAndCancel() }
        async let first = try? busyClient.request(Self.call("reminder_create", arguments: reminder))
        for await _ in firstOpen { break }
        let second = try await busyClient.request(Self.call("calendar_create_event", arguments: event))
        expect(second.isError && dialogs == 1 && guardedWrites == 0, "A second change cannot open a dialog over the first")
        releaseSignal.yield()
        let firstResult = await first
        expect(firstResult?.isError == false && dialogs == 1 && guardedWrites == 1,
               "The first dialog still completes its one write")

        var dismissedByDeadline = false
        let (timed, timedClient) = try await server(.init(
            copyText: { _ in true },
            canDraftCalendarEvent: { true },
            confirmChange: { _ in
                try? await Task.sleep(for: .seconds(2))
                dismissedByDeadline = Task.isCancelled
                return true
            },
            createCalendarEvent: { _, _, _, _, _ in guardedWrites += 1; return true }), deadline: .milliseconds(400))
        defer { timed.stop(); timedClient.session.invalidateAndCancel() }
        let clock = ContinuousClock.now
        let expired = try? await timedClient.request(Self.call("calendar_create_event", arguments: event))
        try? await Task.sleep(for: .milliseconds(200))
        expect((expired?.isError ?? true) && guardedWrites == 1 && timed.receipts.isEmpty
               && dismissedByDeadline && ContinuousClock.now - clock < .seconds(1.5),
               "The deadline dismisses a tier B dialog and its late approval writes nothing")
    }

    private static func openURLRequiresConfirmationAndRespectsCancellation() async throws {
        var confirmedURLs: [URL] = []
        let declineServer = LookToolServer(
            deadline: .now.advanced(by: .seconds(10)),
            handlers: .init(
                copyText: { _ in true },
                confirmOpenURL: { url in
                    confirmedURLs.append(url)
                    return false
                }))
        defer { declineServer.stop() }
        guard case .url(let declineURL, _, let declineToken) = try await declineServer.start().transport else {
            fatalError("Expected URL transport")
        }
        declineServer.arm()
        let declineClient = Client(url: URL(string: declineURL)!, token: declineToken)
        defer { declineClient.session.invalidateAndCancel() }

        let declined = try await declineClient.request(Self.call(
            "open_url", arguments: #"{"url":"https://example.com/secret?token=123"}"#))
        expect(declined.isError && confirmedURLs.count == 1, "Declined open_url returns error")
        expect(declineServer.receipts.last?.outcome == .declined, "Declined open_url recorded as declined")

        // A declined confirmation consumes the turn's hand-over slot so the model cannot nag again.
        let nag = try await declineClient.request(Self.call(
            "open_url", arguments: #"{"url":"https://example.com/again"}"#))
        let nagMaps = try await declineClient.request(Self.call(
            "maps_directions", arguments: #"{"destination":"12 Herzl St"}"#))
        expect(nag.isError && nagMaps.isError && confirmedURLs.count == 1,
               "Declined open_url blocks repeat confirmation prompts in the same turn")

        let approveServer = LookToolServer(
            deadline: .now.advanced(by: .seconds(10)),
            handlers: .init(
                copyText: { _ in true },
                confirmOpenURL: { url in
                    confirmedURLs.append(url)
                    return true
                }))
        defer { approveServer.stop() }
        guard case .url(let approveURL, _, let approveToken) = try await approveServer.start().transport else {
            fatalError("Expected URL transport")
        }
        approveServer.arm()
        let approveClient = Client(url: URL(string: approveURL)!, token: approveToken)
        defer { approveClient.session.invalidateAndCancel() }
        let approved = try await approveClient.request(Self.call(
            "open_url", arguments: #"{"url":"https://example.com/docs"}"#))
        expect(!approved.isError, "Approved open_url succeeds")
        expect(
            approveServer.receipts.last == .init(
                id: 0, kind: .openURL(url: URL(string: "https://example.com/docs")!), outcome: .succeeded),
            "Approved open_url recorded as succeeded with exact validated URL")

        // maps_directions prepares a tier A hand-over without confirmation per owner decision.
        let mapsServer = LookToolServer(
            deadline: .now.advanced(by: .seconds(10)),
            handlers: .init(copyText: { _ in true }))
        defer { mapsServer.stop() }
        guard case .url(let mapsURL, _, let mapsToken) = try await mapsServer.start().transport else {
            fatalError("Expected URL transport")
        }
        mapsServer.arm()
        let mapsClient = Client(url: URL(string: mapsURL)!, token: mapsToken)
        defer { mapsClient.session.invalidateAndCancel() }
        let mapsOK = try await mapsClient.request(Self.call(
            "maps_directions", arguments: #"{"destination":"12 Herzl St"}"#))
        let mapsRepeat = try await mapsClient.request(Self.call(
            "maps_directions", arguments: #"{"destination":"14 Herzl St"}"#))
        expect(!mapsOK.isError && mapsRepeat.isError, "maps_directions succeeds once and refuses a second hand-over")
        expect(mapsServer.receipts.count == 1 && mapsServer.receipts[0].outcome == .succeeded,
               "maps_directions recorded as succeeded")

        // Stop during confirmation immediately cancels the awaiting confirmation task so no dialog outlives the turn.
        let confirmationCancelled = Mutex(false)
        let cancelServer = LookToolServer(
            deadline: .now.advanced(by: .seconds(10)),
            handlers: .init(
                copyText: { _ in true },
                confirmOpenURL: { _ in
                    await withTaskCancellationHandler {
                        try? await Task.sleep(for: .seconds(5))
                        return !Task.isCancelled
                    } onCancel: {
                        confirmationCancelled.withLock { $0 = true }
                    }
                }))
        defer { cancelServer.stop() }
        guard case .url(let cancelURL, _, let cancelToken) = try await cancelServer.start().transport else {
            fatalError("Expected URL transport")
        }
        cancelServer.arm()
        let cancelClient = Client(url: URL(string: cancelURL)!, token: cancelToken)
        defer { cancelClient.session.invalidateAndCancel() }
        let inFlight = Task {
            try? await cancelClient.request(Self.call("open_url", arguments: #"{"url":"https://example.com/late"}"#))
        }
        try await Task.sleep(for: .milliseconds(40))
        cancelServer.stop()
        _ = await inFlight.value
        try await Task.sleep(for: .milliseconds(40))
        expect(confirmationCancelled.withLock { $0 }, "Stop during open_url confirmation cancels the dialog task immediately")
        expect(cancelServer.receipts.isEmpty, "Stop during open_url confirmation prevents recording hand-over")

        // Deadline expiry during confirmation also cancels the awaiting confirmation task without stop().
        let deadlineEntered = Mutex(false)
        let deadlineCancelled = Mutex(false)
        let deadlineServer = LookToolServer(
            deadline: .now.advanced(by: .milliseconds(350)),
            handlers: .init(
                copyText: { _ in true },
                confirmOpenURL: { _ in
                    deadlineEntered.withLock { $0 = true }
                    return await withTaskCancellationHandler {
                        try? await Task.sleep(for: .seconds(5))
                        return !Task.isCancelled
                    } onCancel: {
                        deadlineCancelled.withLock { $0 = true }
                    }
                }))
        defer { deadlineServer.stop() }
        guard case .url(let deadlineURL, _, let deadlineToken) = try await deadlineServer.start().transport else {
            fatalError("Expected URL transport")
        }
        deadlineServer.arm()
        let deadlineClient = Client(url: URL(string: deadlineURL)!, token: deadlineToken)
        defer { deadlineClient.session.invalidateAndCancel() }
        let deadlineCall = try? await deadlineClient.request(
            Self.call("open_url", arguments: #"{"url":"https://example.com/deadline"}"#))
        expect(
            deadlineEntered.withLock { $0 } && deadlineCancelled.withLock { $0 }
                && (deadlineCall?.isError ?? true) && deadlineServer.receipts.isEmpty,
            "Turn deadline cancels open_url confirmation dialog immediately")
    }

    private static func nonLoopbackIPv4Address() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(first) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == AF_INET,
                entry.pointee.ifa_flags & UInt32(IFF_LOOPBACK | IFF_UP) == UInt32(IFF_UP)
            else { continue }
            let addressBits = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                $0.pointee.sin_addr.s_addr.bigEndian
            }
            return [24, 16, 8, 0].map { String((addressBits >> $0) & 0xFF) }.joined(separator: ".")
        }
        return nil
    }

    private static func elapsedDeadlineRefusesCopy() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        var copied = false
        let server = LookToolServer(deadline: deadline, handlers: .init(copyText: { _ in copied = true; return true }))
        defer { server.stop() }
        guard case .url(let url, _, let token) = try await server.start().transport else {
            fatalError("Expected URL transport")
        }
        let client = Client(url: URL(string: url)!, token: token)
        defer { client.session.invalidateAndCancel() }
        server.arm()
        try await ContinuousClock().sleep(until: deadline)
        let result = try? await client.request(Self.call("copy_text", arguments: #"{"text":"expired"}"#))
        expect(result == nil && !copied, "Expired turn does not dispatch even before listener teardown")
        expect(!server.consents(to: .init(handle: "look", tool: "copy_text")), "Expired turn cannot approve")
    }

    private static func idleAndClosedConnectionsCannotDispatch() async throws {
        var copies: [String] = []
        let server = LookToolServer(
            deadline: .now.advanced(by: .seconds(10)), handlers: .init(copyText: { copies.append($0); return true }))
        defer { server.stop() }
        guard case .url(let url, _, let token) = try await server.start().transport,
            let portNumber = URL(string: url)?.port, let port = NWEndpoint.Port(rawValue: UInt16(portNumber))
        else { fatalError("Expected TCP transport") }
        server.arm()
        func connect() -> NetworkConnection<TCP> {
            NetworkConnection(to: .hostPort(host: .ipv4(.loopback), port: port)) { TCP() }
        }
        let idle = (0..<8).map { _ in connect() }
        for connection in idle {
            try await connection.send(Data("POST /mcp".utf8))
        }
        try await Task.sleep(for: .milliseconds(450))
        let client = Client(url: URL(string: url)!, token: token)
        defer { client.session.invalidateAndCancel() }
        let copy = Self.call("copy_text", arguments: #"{"text":"live"}"#)
        let reply = try await client.request(copy)
        withExtendedLifetime(idle) {}
        expect(!reply.isError && copies == ["live"], "Idle headers release capacity before the HTTP client times out")

        let closed = connect()
        let abandoned = Self.call("copy_text", arguments: #"{"text":"abandoned"}"#)
        let wire = "POST /mcp HTTP/1.1\r\nAuthorization: \(token)\r\nContent-Length: \(abandoned.utf8.count)\r\n\r\n"
        try await closed.send(Data((wire + abandoned).utf8), endOfStream: true)
        _ = try? await closed.receive(atLeast: 1, atMost: 8192)
        expect(copies == ["live"], "A complete request followed by a peer close does not copy")
    }

    private struct Client {
        struct Response {
            let status: Int
            let result: [String: JSONValue]?
            var isError: Bool { result?["isError"] != .bool(false) }
        }

        let url: URL
        let token: String
        let session = URLSession(configuration: .ephemeral)

        func request(_ body: String, authorization: String? = nil, origin: String? = nil) async throws -> Response {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 2)
            request.httpMethod = "POST"
            request.setValue(authorization ?? token, forHTTPHeaderField: "Authorization")
            request.setValue(origin, forHTTPHeaderField: "Origin")
            request.httpBody = Data(body.utf8)
            let (data, response) = try await session.data(for: request)
            return Response(
                status: (response as? HTTPURLResponse)?.statusCode ?? 0,
                result: JSONValue(data: data)?.objectValue?["result"]?.objectValue)
        }
    }

    private static func rpc(_ method: String, params: String = "{}") -> String {
        #"{"jsonrpc":"2.0","id":1,"method":"\#(method)","params":\#(params)}"#
    }

    private static func call(_ tool: String, arguments: String) -> String {
        rpc("tools/call", params: #"{"name":"\#(tool)","arguments":\#(arguments)}"#)
    }

    private static func expect(_ condition: Bool, _ message: String) {
        guard !condition else { return }
        print("FAIL: \(message)")
        failures += 1
    }
}
