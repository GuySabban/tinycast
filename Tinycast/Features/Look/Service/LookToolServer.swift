import Foundation
import Network
import Security
import Synchronization

@MainActor
final class LookToolServer {
    private enum Failure: Error { case tokenGenerationFailed }

    struct Handlers {
        var copyText: @MainActor (String) -> Bool
        var canDraftCalendarEvent: @MainActor () -> Bool
        var confirmOpenURL: @MainActor (URL) async -> Bool
        var confirmChange: @MainActor (LookConfirmation) async -> Bool
        var createCalendarEvent: @MainActor (String, Date, Int, String?, String?) -> Bool
        var readCalendarEvents: @MainActor (Date, Date) -> [LookCalendarEvent]?
        var requestReminderAccess: @MainActor () async -> Bool
        var createReminder: @MainActor (String, Date?, String?) -> Bool

        init(
            copyText: @escaping @MainActor (String) -> Bool,
            canDraftCalendarEvent: @escaping @MainActor () -> Bool = { false },
            confirmOpenURL: @escaping @MainActor (URL) async -> Bool = { _ in false },
            confirmChange: @escaping @MainActor (LookConfirmation) async -> Bool = { _ in false },
            createCalendarEvent: @escaping @MainActor (String, Date, Int, String?, String?) -> Bool
                = { _, _, _, _, _ in false },
            readCalendarEvents: @escaping @MainActor (Date, Date) -> [LookCalendarEvent]? = { _, _ in nil },
            requestReminderAccess: @escaping @MainActor () async -> Bool = { false },
            createReminder: @escaping @MainActor (String, Date?, String?) -> Bool = { _, _, _ in false }
        ) {
            self.copyText = copyText
            self.canDraftCalendarEvent = canDraftCalendarEvent
            self.confirmOpenURL = confirmOpenURL
            self.confirmChange = confirmChange
            self.createCalendarEvent = createCalendarEvent
            self.readCalendarEvents = readCalendarEvents
            self.requestReminderAccess = requestReminderAccess
            self.createReminder = createReminder
        }
    }

    private static let versions = ["2025-11-25", "2025-06-18", "2025-03-26"]
    private static let maxConnections = 8
    private static let headerTimeout: Duration = .milliseconds(250)
    private static let requestTimeout: Duration = .seconds(1)
    nonisolated private static let maxHeaderBytes = 8_192
    nonisolated private static let maxBodyBytes = 131_072
    private static let handle = "look"

    private let deadline: ContinuousClock.Instant
    private let allowedTools: [LookTool]
    private let allowedToolSet: Set<LookTool>
    private let handlers: Handlers
    private var task: Task<Void, Never>?
    private var activeConfirmationTask: Task<Bool, Never>?
    private var ready: CheckedContinuation<UInt16, any Error>?
    private var stopped = false
    private var armed = false
    private var isConfirming = false
    private var hasHandOver = false
    private var declinedChange = false
    private var calls = 0
    private var connections = 0
    private let cancelled = Mutex(false)
    private(set) var receipts: [LookToolReceipt] = []

    init(
        deadline: ContinuousClock.Instant,
        allowedTools: [LookTool] = LookTool.actTools,
        handlers: Handlers
    ) {
        self.deadline = deadline
        self.allowedTools = allowedTools
        allowedToolSet = Set(allowedTools)
        self.handlers = handlers
    }

    isolated deinit { task?.cancel() }

    func start() async throws -> AIToolServer {
        try Task.checkCancellation()
        guard !stopped, task == nil, ContinuousClock.now < deadline else { throw CancellationError() }
        var secret = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, secret.count, &secret)
        guard status == errSecSuccess else { throw Failure.tokenGenerationFailed }
        let bearer = "Bearer " + Data(secret).base64EncodedString()
        let listener = try NetworkListener(
            using: .parameters { TCP() }
                .localEndpoint(.hostPort(host: .ipv4(.loopback), port: .any)))
        let port = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                ready = continuation
                task = Task { [weak self] in
                    do {
                        try await listener.onStateUpdate { [weak self] listener, state in
                            switch state {
                            case .ready:
                                guard let port = listener.port?.rawValue else { return }
                                self?.ready?.resume(returning: port)
                                self?.ready = nil
                            case .waiting, .failed:
                                self?.stop()
                            default: break
                            }
                        }.run { [weak self] connection in
                            await self?.receive(connection, bearer: bearer)
                        }
                    } catch {
                        self?.stop()
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.stop() }
        }
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        return AIToolServer(
            handle: Self.handle, title: "Look",
            transport: .url("http://127.0.0.1:\(port)/mcp", headerName: "Authorization", headerValue: bearer))
    }

    func stop() {
        cancelDispatch()
        stopped = true
        activeConfirmationTask?.cancel()
        activeConfirmationTask = nil
        ready?.resume(throwing: CancellationError())
        ready = nil
        task?.cancel()
        task = nil
    }

    func arm() { armed = true }

    nonisolated func cancelDispatch() { cancelled.withLock { $0 = true } }

    func consents(to call: AIToolServerCall) -> Bool {
        guard armed, isActive, !cancelled.withLock({ $0 }), calls < LookTool.Bounds.standard.maxCalls,
            call.handle == Self.handle,
            let tool = LookTool(rawValue: call.tool), allowedToolSet.contains(tool)
        else { return false }
        return true
    }

    private var isActive: Bool { !stopped && !Task.isCancelled && ContinuousClock.now < deadline }

    private func receive(_ connection: NetworkConnection<TCP>, bearer: String) async {
        guard isActive, connections < Self.maxConnections else { return }
        connections += 1
        defer { connections -= 1 }
        let started = ContinuousClock.now
        let expires = min(deadline, started.advanced(by: Self.requestTimeout))
        do {
            let header = try await Self.readBefore(min(expires, started.advanced(by: Self.headerTimeout))) {
                try await Self.readHeader(connection, bearer: bearer)
            }
            let body = try await Self.readBefore(expires) {
                try await Self.readBody(connection, prefix: header.prefix, length: header.length)
            }
            try await respondWhileConnected(connection, body: body, expires: expires)
        } catch let error as HTTPFailure {
            try? await Self.send(connection, status: error.status, body: nil)
        } catch {
            return
        }
    }

    private struct HTTPFailure: Error {
        let status: String
    }

    nonisolated private static func readBefore<Value: Sendable>(
        _ deadline: ContinuousClock.Instant, _ read: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        try await withThrowingTaskGroup(of: Value.self) { group in
            group.addTask(operation: read)
            group.addTask {
                try await ContinuousClock().sleep(until: deadline)
                throw HTTPFailure(status: "408 Request Timeout")
            }
            defer { group.cancelAll() }
            guard let value = try await group.next(), ContinuousClock.now < deadline else {
                throw HTTPFailure(status: "408 Request Timeout")
            }
            return value
        }
    }

    nonisolated private static func readHeader(
        _ connection: NetworkConnection<TCP>, bearer: String
    ) async throws -> (prefix: Data, length: Int) {
        var bytes = Data()
        while true {
            let message = try await connection.receive(atLeast: 1, atMost: 8192)
            guard !message.metadata.endOfStream else { throw CancellationError() }
            bytes.append(message.content)
            if let separator = bytes.range(of: Data("\r\n\r\n".utf8)) {
                guard separator.lowerBound <= maxHeaderBytes,
                    let header = String(data: bytes[..<separator.lowerBound], encoding: .utf8)
                else { throw HTTPFailure(status: "400 Bad Request") }
                return (Data(bytes[separator.upperBound...]), try contentLength(header, bearer: bearer))
            }
            guard bytes.count <= maxHeaderBytes else {
                throw HTTPFailure(status: "431 Request Header Fields Too Large")
            }
        }
    }

    nonisolated private static func readBody(
        _ connection: NetworkConnection<TCP>, prefix: Data, length: Int
    ) async throws -> Data {
        var bytes = prefix
        while bytes.count < length {
            let message = try await connection.receive(atLeast: 1, atMost: min(8192, length - bytes.count))
            guard !message.metadata.endOfStream else { throw CancellationError() }
            bytes.append(message.content)
        }
        guard bytes.count == length else { throw HTTPFailure(status: "400 Bad Request") }
        return bytes
    }

    private func respondWhileConnected(
        _ connection: NetworkConnection<TCP>, body: Data, expires: ContinuousClock.Instant
    ) async throws {
        let peerClosed = Mutex(false)
        try await withThrowingTaskGroup(of: Void.self) { group in
            // Observe a queued TCP close, even if it arrived separately from the complete request.
            group.addTask {
                _ = try? await connection.receive(atLeast: 1, atMost: 1)
                peerClosed.withLock { $0 = true }
            }
            defer { group.cancelAll() }
            try await Task.sleep(for: .milliseconds(10))
            let canStart = {
                ContinuousClock.now < expires && connection.state == .ready && !peerClosed.withLock { $0 }
            }
            let isPeerAlive = {
                ContinuousClock.now < self.deadline && connection.state == .ready && !peerClosed.withLock { $0 }
            }
            guard isActive, canStart() else { return }
            let result = try await respond(body, canStart: canStart, isPeerAlive: isPeerAlive)
            guard isActive, isPeerAlive() else { return }
            try await Self.send(connection, status: result == nil ? "202 Accepted" : "200 OK", body: result)
        }
    }

    nonisolated private static func contentLength(_ header: String, bearer: String) throws -> Int {
        let lines = header.components(separatedBy: "\r\n")
        guard lines.first == "POST /mcp HTTP/1.1" else {
            throw HTTPFailure(status: "405 Method Not Allowed")
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { throw HTTPFailure(status: "400 Bad Request") }
            let key = line[..<colon].lowercased()
            guard headers[key] == nil else { throw HTTPFailure(status: "400 Bad Request") }
            headers[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["origin"] == nil, let authorization = headers["authorization"],
            matches(authorization, bearer)
        else { throw HTTPFailure(status: "403 Forbidden") }
        guard headers["transfer-encoding"] == nil,
            let value = headers["content-length"], let count = Int(value), count > 0, count <= maxBodyBytes
        else { throw HTTPFailure(status: "413 Content Too Large") }
        return count
    }

    nonisolated private static func matches(_ candidate: String, _ secret: String) -> Bool {
        guard candidate.utf8.count == secret.utf8.count else { return false }
        return zip(candidate.utf8, secret.utf8).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private func respond(
        _ body: Data, canStart: () -> Bool, isPeerAlive: () -> Bool
    ) async throws -> Data? {
        guard let request = JSONValue(data: body)?.objectValue,
            request["jsonrpc"] == .string("2.0"), let method = request["method"]?.stringValue
        else { throw HTTPFailure(status: "400 Bad Request") }
        guard let id = request["id"] else { return nil }
        guard id.stringValue != nil || id.doubleValue != nil else { throw HTTPFailure(status: "400 Bad Request") }
        let params = request["params"]?.objectValue ?? [:]
        var response: [String: JSONValue] = ["jsonrpc": .string("2.0"), "id": id]
        switch method {
        case "initialize":
            let version = params["protocolVersion"]?.stringValue ?? ""
            response["result"] = .object([
                "protocolVersion": .string(Self.versions.contains(version) ? version : Self.versions[0]),
                "capabilities": .object(["tools": .object([:])]),
                "serverInfo": .object(["name": .string("Spotcast Look"), "version": .string("1")]),
            ])
        case "ping": response["result"] = .object([:])
        case "tools/list":
            response["result"] = .object(["tools": .array(allowedTools.map { tool in
                .object([
                    "name": .string(tool.rawValue),
                    "description": .string(tool.description),
                    "inputSchema": tool.inputSchema,
                    "annotations": .object([
                        "readOnlyHint": .bool(false),
                        "openWorldHint": .bool(tool == .openURL || tool == .mapsDirections),
                    ]),
                ])
            })])
        case "tools/call": response["result"] = await call(params, canStart: canStart, isPeerAlive: isPeerAlive)
        default:
            response["error"] = .object(["code": .number(-32601), "message": .string("Unknown method.")])
        }
        return try JSONSerialization.data(withJSONObject: response.mapValues(\.jsonObject))
    }

    private func call(
        _ params: [String: JSONValue], canStart: () -> Bool, isPeerAlive: () -> Bool
    ) async -> JSONValue {
        guard armed else { return result("The Look turn has not started.", error: true) }
        guard calls < LookTool.Bounds.standard.maxCalls else { return result("Tool call limit reached.", error: true) }
        calls += 1
        guard let name = params["name"]?.stringValue,
            let tool = LookTool(rawValue: name), allowedToolSet.contains(tool)
        else {
            return result("Tool unavailable.", error: true)
        }
        let invocation: LookTool.Invocation
        do {
            invocation = try tool.validate(arguments: params["arguments"] ?? .null, now: Date())
        } catch {
            return result(error.modelMessage, error: true)
        }

        switch invocation {
        case .copyText(let text):
            guard let copied = performSync(canDispatch: canStart, { handlers.copyText(text) }) else {
                return result("The Look turn has ended.", error: true)
            }
            record(.copyText(text: text), outcome: copied ? .succeeded : .failed)
            return copied ? result("Copied text to the clipboard.") : result("Copy failed.", error: true)

        case .calendarDraftEvent(let title, let start, let durationMinutes, let location, let notes):
            guard !hasHandOver else {
                return result("Only one hand-over action is allowed per Look turn.", error: true)
            }
            guard let available = performSync(canDispatch: canStart, { handlers.canDraftCalendarEvent() }) else {
                return result("The Look turn has ended.", error: true)
            }
            if available { hasHandOver = true }
            record(
                .calendarDraftEvent(
                    title: title, start: start, durationMinutes: durationMinutes,
                    location: location, notes: notes),
                outcome: available ? .succeeded : .failed)
            return available
                ? result("Prepared the event editor draft.")
                : result("Calendar is turned off or access is not granted in Settings.", error: true)

        case .mailDraft(let to, let subject, _, let url):
            guard !hasHandOver else {
                return result("Only one hand-over action is allowed per Look turn.", error: true)
            }
            guard performSync(canDispatch: canStart, { true }) != nil else {
                return result("The Look turn has ended.", error: true)
            }
            hasHandOver = true
            record(.mailDraft(to: to, subject: subject, url: url), outcome: .succeeded)
            return result("Prepared an email draft in the default mail app.")

        case .mapsDirections(let destination, let url):
            guard !hasHandOver else {
                return result("Only one hand-over action is allowed per Look turn.", error: true)
            }
            guard performSync(canDispatch: canStart, { true }) != nil else {
                return result("The Look turn has ended.", error: true)
            }
            hasHandOver = true
            record(.mapsDirections(destination: destination, url: url), outcome: .succeeded)
            return result("Prepared directions in Apple Maps.")

        case .openURL(let url):
            return await runConfirmedHandOver(
                kind: .openURL(url: url),
                approvedMessage: "Approved opening URL in the default browser.",
                declinedMessage: "The person declined to open the URL.",
                canStart: canStart, isPeerAlive: isPeerAlive,
                confirm: { [handlers] in await handlers.confirmOpenURL(url) })

        case .calendarCreateEvent(let title, let start, let durationMinutes, let location, let notes):
            guard let confirmation = LookConfirmation(invocation) else {
                return result("Tool unavailable.", error: true)
            }
            guard let available = performSync(canDispatch: canStart, { handlers.canDraftCalendarEvent() }) else {
                return result("The Look turn has ended.", error: true)
            }
            guard available else {
                return result("Calendar is turned off or access is not granted in Settings.", error: true)
            }
            return await runConfirmedChange(
                kind: .calendarCreateEvent(
                    title: title, start: start, durationMinutes: durationMinutes,
                    location: location, notes: notes),
                confirmation: confirmation,
                doneMessage: "Saved the event to the calendar.",
                failedMessage: "The event could not be saved.",
                canStart: canStart, isPeerAlive: isPeerAlive,
                perform: { [handlers] in
                    handlers.canDraftCalendarEvent()
                        && handlers.createCalendarEvent(title, start, durationMinutes, location, notes)
                })

        case .calendarRead(let start, let end):
            guard let confirmation = LookConfirmation(invocation) else {
                return result("Tool unavailable.", error: true)
            }
            guard let available = performSync(canDispatch: canStart, { handlers.canDraftCalendarEvent() }) else {
                return result("The Look turn has ended.", error: true)
            }
            guard available else {
                return result("Calendar is turned off or access is not granted in Settings.", error: true)
            }
            return await runConfirmed(
                kind: .calendarRead(start: start, end: end, sent: 0),
                confirmation: confirmation,
                failedMessage: "The calendar could not be read.",
                canStart: canStart, isPeerAlive: isPeerAlive,
                perform: { [handlers] in
                    guard handlers.canDraftCalendarEvent(), let found = handlers.readCalendarEvents(start, end)
                    else { return nil }
                    let events = LookCalendarReading.sendable(found)
                    return (
                        .calendarRead(start: start, end: end, sent: events.count),
                        LookCalendarReading.reply(events, hasMore: found.count > events.count)
                    )
                })

        case .reminderCreate(let title, let due, let notes):
            guard let confirmation = LookConfirmation(invocation) else {
                return result("Tool unavailable.", error: true)
            }
            return await runConfirmedChange(
                kind: .reminderCreate(title: title, due: due, notes: notes),
                confirmation: confirmation,
                doneMessage: "Created the reminder.",
                failedMessage: "The reminder could not be created; Reminders access may not be granted.",
                canStart: canStart, isPeerAlive: isPeerAlive,
                prepare: { [handlers] in await handlers.requestReminderAccess() },
                perform: { [handlers] in handlers.createReminder(title, due, notes) })

        default:
            return result("Tool unavailable.", error: true)
        }
    }

    private func runConfirmedChange(
        kind: LookToolReceipt.Kind,
        confirmation: LookConfirmation,
        doneMessage: String,
        failedMessage: String,
        canStart: () -> Bool,
        isPeerAlive: () -> Bool,
        prepare: @escaping @MainActor () async -> Bool = { true },
        perform: () -> Bool
    ) async -> JSONValue {
        await runConfirmed(
            kind: kind, confirmation: confirmation, failedMessage: failedMessage,
            canStart: canStart, isPeerAlive: isPeerAlive, prepare: prepare,
            perform: { perform() ? (kind, doneMessage) : nil })
    }

    /// `perform` returns the receipt and the model's reply, or nil when nothing was done or sent.
    private func runConfirmed(
        kind: LookToolReceipt.Kind,
        confirmation: LookConfirmation,
        failedMessage: String,
        canStart: () -> Bool,
        isPeerAlive: () -> Bool,
        prepare: @escaping @MainActor () async -> Bool = { true },
        perform: () -> (LookToolReceipt.Kind, String)?
    ) async -> JSONValue {
        guard !declinedChange else {
            return result("The person declined a confirmation in this Look turn; do not ask again.", error: true)
        }
        guard !isConfirming else {
            return result("Another confirmation is already open.", error: true)
        }
        guard !cancelled.withLock({ $0 }), isActive, canStart() else {
            return result("The Look turn has ended.", error: true)
        }
        isConfirming = true
        defer { isConfirming = false }
        let approved = await awaitConfirmation { [handlers] in await handlers.confirmChange(confirmation) }
        guard !cancelled.withLock({ $0 }), isActive, isPeerAlive() else {
            return result("The Look turn has ended.", error: true)
        }
        guard approved else {
            declinedChange = true
            record(kind, outcome: .declined)
            return result("The person declined.", error: true)
        }
        let prepared = await prepare()
        guard !cancelled.withLock({ $0 }), isActive, isPeerAlive() else {
            return result("The Look turn has ended.", error: true)
        }
        guard prepared else {
            record(kind, outcome: .failed)
            return result(failedMessage, error: true)
        }
        guard let done = performSync(canDispatch: isPeerAlive, perform) else {
            return result("The Look turn has ended.", error: true)
        }
        guard let (doneKind, reply) = done else {
            record(kind, outcome: .failed)
            return result(failedMessage, error: true)
        }
        record(doneKind, outcome: .succeeded)
        return result(reply)
    }

    private func runConfirmedHandOver(
        kind: LookToolReceipt.Kind,
        approvedMessage: String,
        declinedMessage: String,
        canStart: () -> Bool,
        isPeerAlive: () -> Bool,
        confirm: @escaping @MainActor () async -> Bool
    ) async -> JSONValue {
        guard !hasHandOver else {
            return result("Only one hand-over action is allowed per Look turn.", error: true)
        }
        guard !isConfirming else {
            return result("Another confirmation is already open.", error: true)
        }
        guard !cancelled.withLock({ $0 }), isActive, canStart() else {
            return result("The Look turn has ended.", error: true)
        }
        isConfirming = true
        defer { isConfirming = false }
        let approved = await awaitConfirmation(confirm)
        guard !cancelled.withLock({ $0 }), isActive, isPeerAlive() else {
            return result("The Look turn has ended.", error: true)
        }
        guard !hasHandOver else {
            return result("Only one hand-over action is allowed per Look turn.", error: true)
        }
        hasHandOver = true
        guard approved else {
            record(kind, outcome: .declined)
            return result(declinedMessage, error: true)
        }
        guard performSync(canDispatch: isPeerAlive, { true }) != nil else {
            return result("The Look turn has ended.", error: true)
        }
        record(kind, outcome: .succeeded)
        return result(approvedMessage)
    }

    private func awaitConfirmation(_ confirm: @escaping @MainActor () async -> Bool) async -> Bool {
        let confirmTask = Task { @MainActor in await confirm() }
        activeConfirmationTask = confirmTask
        let watchdog = Task { @MainActor [deadline] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            confirmTask.cancel()
        }
        defer {
            watchdog.cancel()
            confirmTask.cancel()
            if activeConfirmationTask == confirmTask { activeConfirmationTask = nil }
        }
        return await confirmTask.value
    }

    private func record(_ kind: LookToolReceipt.Kind, outcome: LookToolReceipt.Outcome) {
        receipts.append(LookToolReceipt(id: receipts.count, kind: kind, outcome: outcome))
    }

    private func performSync<Value>(canDispatch: () -> Bool, _ action: () -> Value) -> Value? {
        cancelled.withLock { cancelled in
            guard !cancelled, isActive, canDispatch() else { return nil }
            return action()
        }
    }

    private func result(_ message: String, error: Bool = false) -> JSONValue {
        .object([
            "content": .array([.object(["type": .string("text"), "text": .string(message)])]),
            "isError": .bool(error),
        ])
    }

    nonisolated private static func send(
        _ connection: NetworkConnection<TCP>, status: String, body: Data?
    ) async throws {
        let body = body ?? Data()
        var response = Data(
            ("HTTP/1.1 \(status)\r\nContent-Type: application/json\r\n"
                + "Cache-Control: no-store\r\nConnection: close\r\n"
                + "Content-Length: \(body.count)\r\n\r\n").utf8)
        response.append(body)
        try await connection.send(response, endOfStream: true)
    }
}
