import Foundation
import Network
import Security
import Synchronization

@MainActor
final class LookToolServer {
    private enum Failure: Error { case tokenGenerationFailed }

    struct CopyReceipt: Equatable, Sendable {
        let text: String
        let copied: Bool
    }

    private static let tool = LookTool.copyText
    private static let versions = ["2025-11-25", "2025-06-18", "2025-03-26"]
    private static let maxConnections = 8
    private static let headerTimeout: Duration = .milliseconds(250)
    private static let requestTimeout: Duration = .seconds(1)
    nonisolated private static let maxHeaderBytes = 8_192
    nonisolated private static let maxBodyBytes = 131_072
    private static let handle = "look"

    private let deadline: ContinuousClock.Instant
    private let copy: (String) -> Bool
    private var task: Task<Void, Never>?
    private var ready: CheckedContinuation<UInt16, any Error>?
    private var stopped = false
    private var armed = false
    private var calls = 0
    private var connections = 0
    private let cancelled = Mutex(false)
    private(set) var copyReceipts: [CopyReceipt] = []

    init(deadline: ContinuousClock.Instant, copy: @escaping (String) -> Bool) {
        self.deadline = deadline
        self.copy = copy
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
        ready?.resume(throwing: CancellationError())
        ready = nil
        task?.cancel()
        task = nil
    }

    func arm() { armed = true }

    nonisolated func cancelDispatch() { cancelled.withLock { $0 = true } }

    func consents(to call: AIToolServerCall) -> Bool {
        armed && isActive && !cancelled.withLock { $0 } && calls < LookTool.Bounds.standard.maxCalls
            && call.handle == Self.handle && call.tool == Self.tool.rawValue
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
            let canRespond = {
                ContinuousClock.now < expires && connection.state == .ready && !peerClosed.withLock { $0 }
            }
            guard isActive, canRespond() else { return }
            let result = try respond(body, canDispatch: canRespond)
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

    private func respond(_ body: Data, canDispatch: () -> Bool) throws -> Data? {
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
            response["result"] = .object(["tools": .array([.object([
                "name": .string(Self.tool.rawValue), "description": .string(Self.tool.description),
                "inputSchema": Self.tool.inputSchema,
                "annotations": .object(["readOnlyHint": .bool(false), "openWorldHint": .bool(false)]),
            ])])])
        case "tools/call": response["result"] = call(params, canDispatch: canDispatch)
        default:
            response["error"] = .object(["code": .number(-32601), "message": .string("Unknown method.")])
        }
        return try JSONSerialization.data(withJSONObject: response.mapValues(\.jsonObject))
    }

    private func call(_ params: [String: JSONValue], canDispatch: () -> Bool) -> JSONValue {
        guard armed else { return result("The Look turn has not started.", error: true) }
        guard calls < LookTool.Bounds.standard.maxCalls else { return result("Tool call limit reached.", error: true) }
        calls += 1
        guard params["name"]?.stringValue == Self.tool.rawValue else {
            return result("Tool unavailable.", error: true)
        }
        do {
            let invocation = try Self.tool.validate(arguments: params["arguments"] ?? .null, now: Date())
            guard case .copyText(let text) = invocation, let copied = performCopy(text, canDispatch: canDispatch) else {
                return result("The Look turn has ended.", error: true)
            }
            copyReceipts.append(CopyReceipt(text: text, copied: copied))
            return copied ? result("Copied text to the clipboard.") : result("Copy failed.", error: true)
        } catch {
            return result(error.modelMessage, error: true)
        }
    }

    private func performCopy(_ text: String, canDispatch: () -> Bool) -> Bool? {
        cancelled.withLock { cancelled in
            guard !cancelled, isActive, canDispatch() else { return nil }
            return copy(text)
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
