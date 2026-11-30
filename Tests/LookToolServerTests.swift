import Foundation
import Network

@main
@MainActor
struct LookToolServerTests {
    private static var failures = 0

    static func main() async throws {
        try await servesOnlyCopyWithTheTurnToken()
        try await elapsedDeadlineRefusesCopy()
        try await idleAndClosedConnectionsCannotDispatch()
        if failures > 0 { exit(1) }
        print("LookToolServerTests passed")
    }

    private static func servesOnlyCopyWithTheTurnToken() async throws {
        var copies: [String] = []
        let server = LookToolServer(deadline: .now.advanced(by: .seconds(10))) { copies.append($0); return true }
        let next = LookToolServer(deadline: .now.advanced(by: .seconds(10))) { _ in false }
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
        expect(server.consents(to: .init(handle: "look", tool: "copy_text")), "Only typed copy can be approved")
        expect(!server.consents(to: .init(handle: "other", tool: "copy_text")), "Wrong server refused")
        expect(!server.consents(to: .init(handle: "look", tool: "open_url")), "Wrong tool refused")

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
        let onlyTool = advertised.first?.objectValue
        expect(advertised.count == 1 && onlyTool?["name"] == .string("copy_text"), "Only copy_text advertised")
        expect(onlyTool?["inputSchema"] == LookTool.copyText.inputSchema, "Reuses the validated schema")
        expect(onlyTool?["annotations"]?.objectValue?["readOnlyHint"] == .bool(false), "Not declared read-only")

        let wrongTool = try await client.request(Self.call("open_url", arguments: "{}"))
        let badArgs = try await client.request(Self.call("copy_text", arguments: #"{"text":"hi","extra":0}"#))
        let bidi = try await client.request(Self.call("copy_text", arguments: #"{"text":"שלום\u200F"}"#))
        expect(wrongTool.isError && badArgs.isError && bidi.isError, "Wrong tool, field and RLM refused")
        expect(copies.isEmpty, "Invalid calls do not reach the pasteboard sink")
        let text = "שלום / 👩\u{200D}💻 / می\u{200C}خواهم"
        let unicode = try await client.request(Self.call("copy_text", arguments: #"{"text":"\#(text)"}"#))
        expect(!unicode.isError && copies == [text], "Preserves Hebrew, ZWJ emoji and Persian ZWNJ")
        for _ in 0..<4 {
            let allowed = try await client.request(copy)
            expect(!allowed.isError, "Up to eight calls including invalid ones")
        }
        let excess = try await client.request(copy)
        expect(excess.isError && copies.count == 5, "Ninth call is refused before copy")
        server.stop()
        expect(!server.consents(to: .init(handle: "look", tool: "copy_text")), "No approval after stop")
        let stopped = try? await client.request(copy)
        expect(stopped == nil && copies.count == 5, "Stopped listener does not dispatch")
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
        let server = LookToolServer(deadline: deadline) { _ in copied = true; return true }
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
        let server = LookToolServer(deadline: .now.advanced(by: .seconds(10))) { copies.append($0); return true }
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
