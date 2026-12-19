import Foundation

@MainActor
final class LookTurns {
    enum Failure: Error { case unverifiedEndpoint, timedOut, incompleteReply, invalidImage, alreadyStarted }

    struct ActResult: Sendable {
        let reply: String
        let receipts: [LookToolReceipt]
    }

    struct ActFailure: Error {
        let underlying: any Error
        let receipts: [LookToolReceipt]
    }

    private let image: AIImage
    private let context: LookPrompt.Context
    private let model: String
    private let launch: InstalledAILaunch
    private let workspace: URL
    private let allowedTools: [LookTool]
    private let handlers: LookToolServer.Handlers
    private let suggestDuration: Duration
    private let actDuration: Duration
    private var didSuggest = false
    private var didAct = false

    init(
        image: AIImage, context: LookPrompt.Context, model: String, launch: InstalledAILaunch = .init(),
        supportDirectory: URL = AppPaths.applicationSupport(),
        allowedTools: [LookTool] = LookTool.actTools,
        handlers: LookToolServer.Handlers = .init(copyText: { Paster.copyPlainText($0) }),
        suggestDuration: Duration = .seconds(LookTool.Bounds.standard.maxDuration),
        actDuration: Duration = .seconds(LookTool.Bounds.standard.maxDuration)
    ) {
        self.image = image
        self.allowedTools = allowedTools
        self.context = LookPrompt.Context(
            appName: context.appName, bundleID: context.bundleID, windowTitle: context.windowTitle,
            date: context.date, timeZone: context.timeZone, language: context.language, tools: allowedTools)
        self.model = model
        self.launch = launch
        workspace = supportDirectory.appending(path: "InstalledAI/Look/Workspace", directoryHint: .isDirectory)
        self.handlers = handlers
        self.suggestDuration = min(suggestDuration, .seconds(LookTool.Bounds.standard.maxDuration))
        self.actDuration = min(actDuration, .seconds(LookTool.Bounds.standard.maxDuration))
    }

    func suggest() async throws -> [LookSuggestion] {
        try Task.checkCancellation()
        guard !didSuggest, !didAct else { throw Failure.alreadyStarted }
        didSuggest = true
        let request = request(LookPrompt.suggestMessage(context: context), instructions: LookPrompt.suggestInstructions)
        let reply = try await replyBeforeDeadline(.now.advanced(by: suggestDuration)) {
            try await self.generate(request, server: nil, offered: nil)
        }
        return LookSuggestion.parse(reply)
    }

    func act(_ action: LookPrompt.ChosenAction) async throws -> ActResult {
        try Task.checkCancellation()
        guard !didAct else { throw Failure.alreadyStarted }
        didAct = true
        let deadline = ContinuousClock.now.advanced(by: actDuration)
        let server = LookToolServer(deadline: deadline, allowedTools: allowedTools, handlers: handlers)
        let request = request(
            LookPrompt.actMessage(context: context, action: action), instructions: LookPrompt.actInstructions)
        do {
            let reply = try await withTaskCancellationHandler {
                try await replyBeforeDeadline(deadline) {
                    defer { server.stop() }
                    let offered = try await server.start()
                    return try await self.generate(request, server: server, offered: offered)
                }
            } onCancel: {
                server.cancelDispatch()
            }
            return ActResult(reply: reply, receipts: server.receipts)
        } catch {
            guard !server.receipts.isEmpty else { throw error }
            throw ActFailure(underlying: error, receipts: server.receipts)
        }
    }

    private func replyBeforeDeadline(
        _ deadline: ContinuousClock.Instant, operation: @escaping @MainActor @Sendable () async throws -> String
    ) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await ContinuousClock().sleep(until: deadline)
                throw Failure.timedOut
            }
            defer { group.cancelAll() }
            guard let reply = try await group.next() else { throw Failure.incompleteReply }
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw Failure.timedOut }
            return reply
        }
    }

    private func request(_ text: String, instructions: String) -> AIRequest {
        AIRequest(instructions: instructions, messages: [AIMessage(role: .user, text: text, images: [image])])
    }

    private func generate(_ request: AIRequest, server: LookToolServer?, offered: AIToolServer?) async throws -> String {
        try Task.checkCancellation()
        guard !image.data.isEmpty, image.data.count <= AIAttachmentBudget.maxBytes,
            image.mimeType == "image/png" || image.mimeType == "image/jpeg"
        else { throw Failure.invalidImage }
        guard !LookCodexEndpoint.hasEnvironmentOverride(launch.inherited(for: .codex).keys) else {
            throw Failure.unverifiedEndpoint
        }
        let client = CodexAppServerClient(
            workspace: workspace, requireBareMCPNames: true,
            configurationOverrides: ["-c", #"model_provider="openai""#, "-c", #"web_search="disabled""#])
        let runner = CodexTurnRunner(client: client)
        client.launchSettings = { [launch] in
            var settings = launch
            let env = settings.inherited(for: .codex)
            let exceptions = [env["NO_PROXY"], env["no_proxy"], "127.0.0.1"].compactMap { $0 }.joined(separator: ",")
            settings.environment["NO_PROXY"] = exceptions
            settings.environment["no_proxy"] = exceptions
            return settings
        }
        client.onNotification = { [weak runner] method, params in runner?.handle(method: method, params: params) }
        client.onExit = { [weak runner] _ in runner?.reset() }
        var endpointRefused = false
        runner.validateNewThread = { response in
            guard LookCodexEndpoint.isOpenAIThread(response) else {
                endpointRefused = true
                throw Failure.unverifiedEndpoint
            }
            server?.arm()
        }
        let session = offered.map { descriptor in
            AIToolServerSession(rounds: nil, servers: { [descriptor] }, consent: { call in
                await server?.consents(to: call) == true
            })
        }

        defer {
            server?.stop()
            runner.reset()
            client.stop()
        }
        return try await withTaskCancellationHandler {
            do {
                try await client.start(toolServers: offered.map { [$0] } ?? [])
                try await verifyEndpoint(client)
                var reply = ""
                for try await event in runner.stream(request, model: model, effort: nil, toolServers: session) {
                    switch event {
                    case .text(let delta): reply += delta
                    case .finished:
                        try Task.checkCancellation()
                        return reply
                    default: break
                    }
                }
                throw Failure.incompleteReply
            } catch {
                try Task.checkCancellation()
                if endpointRefused { throw Failure.unverifiedEndpoint }
                throw error
            }
        } onCancel: {
            Task { @MainActor in
                runner.reset()
                client.stop()
            }
        }
    }

    private func verifyEndpoint(_ client: CodexAppServerClient) async throws {
        let account = try await client.request(method: "account/read", params: ["refreshToken": false])
        guard LookCodexEndpoint.isChatGPTAccount(account) else { throw Failure.unverifiedEndpoint }
        let config = try await client.request(
            method: "config/read", params: ["cwd": workspace.path, "includeLayers": false])
        let requirements = try await client.request(method: "configRequirements/read")
        guard LookCodexEndpoint.isOpenAI(config, requirements: requirements["requirements"]) else {
            throw Failure.unverifiedEndpoint
        }
    }
}
