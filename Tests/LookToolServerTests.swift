import Foundation
import Network

@main
@MainActor
struct LookToolServerTests {
    private static var failures = 0

    static func main() async throws {
        try await servesTierAToolsWithTheTurnToken()
        try await openURLRequiresConfirmationAndRespectsCancellation()
        try await elapsedDeadlineRefusesCopy()
        try await idleAndClosedConnectionsCannotDispatch()
        if failures > 0 { exit(1) }
        print("LookToolServerTests passed")
    }

    private static func servesTierAToolsWithTheTurnToken() async throws {
        var copies: [String] = []
        var mailURLs: [URL] = []
        var mapsURLs: [URL] = []
        var calendarAvailable = true
        let server = LookToolServer(
            deadline: .now.advanced(by: .seconds(10)),
            handlers: .init(
                copyText: { copies.append($0); return true },
                canDraftCalendarEvent: { calendarAvailable },
                openMailDraft: { mailURLs.append($0); return true },
                confirmOpenURL: { _ in false },
                openURL: { _ in false },
                openMapsDirections: { mapsURLs.append($0); return true }))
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
        expect(!server.consents(to: .init(handle: "look", tool: "calendar_create_event")), "Tier B calendar refused")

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
        expect(names == LookTool.tierATools.map(\.rawValue), "All five tier A tools advertised: \(names)")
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

        let cal = try await client.request(Self.call(
            "calendar_draft_event",
            arguments: #"{"title":"Standup","start":"2026-12-01T10:00:00Z","duration_minutes":45,"location":"HQ"}"#))
        expect(!cal.isError, "calendar_draft_event succeeds when calendar is available")
        calendarAvailable = false
        let calUnavailable = try await client.request(Self.call(
            "calendar_draft_event",
            arguments: #"{"title":"Standup","start":"2026-12-01T10:00:00Z"}"#))
        expect(calUnavailable.isError, "calendar_draft_event errors when calendar is unavailable")

        let mail = try await client.request(Self.call(
            "mail_draft",
            arguments: #"{"to":["dana@example.com"],"subject":"Hello","body":"Line 1"}"#))
        expect(!mail.isError && mailURLs.count == 1 && mailURLs[0].scheme == "mailto", "mail_draft opens mailto URL")

        let maps = try await client.request(Self.call(
            "maps_directions",
            arguments: #"{"destination":"12 Herzl St, Tel Aviv"}"#))
        expect(!maps.isError && mapsURLs.count == 1 && mapsURLs[0].scheme == "maps", "maps_directions opens maps URL")

        // 8 calls total already used (3 invalid + 5 valid); 9th must be refused.
        let excess = try await client.request(copy)
        expect(excess.isError && copies.count == 1, "Ninth call is refused before copy")
        server.stop()
        expect(!server.consents(to: .init(handle: "look", tool: "copy_text")), "No approval after stop")
        let stopped = try? await client.request(copy)
        expect(stopped == nil && copies.count == 1, "Stopped listener does not dispatch")
    }

    private static func openURLRequiresConfirmationAndRespectsCancellation() async throws {
        var confirmedURLs: [URL] = []
        var openedURLs: [URL] = []
        var approveNext = false
        let server = LookToolServer(
            deadline: .now.advanced(by: .seconds(10)),
            handlers: .init(
                copyText: { _ in true },
                confirmOpenURL: { url in
                    confirmedURLs.append(url)
                    return approveNext
                },
                openURL: { url in
                    openedURLs.append(url)
                    return true
                }))
        defer { server.stop() }
        guard case .url(let url, _, let token) = try await server.start().transport else {
            fatalError("Expected URL transport")
        }
        server.arm()
        let client = Client(url: URL(string: url)!, token: token)
        defer { client.session.invalidateAndCancel() }

        let declined = try await client.request(Self.call(
            "open_url", arguments: #"{"url":"https://example.com/secret?token=123"}"#))
        expect(declined.isError && openedURLs.isEmpty && confirmedURLs.count == 1, "Declined open_url does not open")
        expect(server.receipts.last?.outcome == .declined, "Declined open_url recorded as declined")

        approveNext = true
        let approved = try await client.request(Self.call(
            "open_url", arguments: #"{"url":"https://example.com/docs"}"#))
        expect(!approved.isError && openedURLs.map(\.absoluteString) == ["https://example.com/docs"],
               "Approved open_url opens the exact validated URL")
        expect(server.receipts.last?.outcome == .succeeded, "Approved open_url recorded as succeeded")

        // Cancellation while waiting for user confirmation must prevent opening even if confirm returns true.
        var lateOpened = false
        let cancelServer = LookToolServer(
            deadline: .now.advanced(by: .seconds(10)),
            handlers: .init(
                copyText: { _ in true },
                confirmOpenURL: { _ in
                    try? await Task.sleep(for: .milliseconds(150))
                    return true
                },
                openURL: { _ in lateOpened = true; return true }))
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
        try await Task.sleep(for: .milliseconds(150))
        expect(!lateOpened, "Stop during open_url confirmation prevents opening URL")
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
