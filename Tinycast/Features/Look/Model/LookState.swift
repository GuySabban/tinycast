import Foundation

/// Pure state and row projection for the Look screen, kept free of AppKit and SwiftUI.
enum LookCodexReadiness: Equatable, Sendable {
    struct Snapshot: Equatable, Sendable {
        enum Connection: Equatable, Sendable {
            case starting
            case signedOut
            case notInstalled
            case failed(String)
            case connected
        }

        struct Model: Equatable, Sendable {
            let id: String
            let isDefault: Bool
        }

        let aiEnabled: Bool
        let codexEnabled: Bool
        let connection: Connection
        let isChatGPTAccount: Bool
        let models: [Model]
        let preferredModelID: String?

        init(
            aiEnabled: Bool, codexEnabled: Bool, connection: Connection,
            isChatGPTAccount: Bool = true, models: [Model], preferredModelID: String?
        ) {
            self.aiEnabled = aiEnabled
            self.codexEnabled = codexEnabled
            self.connection = connection
            self.isChatGPTAccount = isChatGPTAccount
            self.models = models
            self.preferredModelID = preferredModelID
        }
    }

    case ready(model: String)
    case aiDisabled
    case codexDisabled
    case notInstalled
    case signedOut
    case starting
    case unavailable(String)

    static func resolve(_ snapshot: Snapshot) -> Self {
        guard snapshot.aiEnabled else { return .aiDisabled }
        guard snapshot.codexEnabled else { return .codexDisabled }
        switch snapshot.connection {
        case .starting:
            return .starting
        case .signedOut:
            return .signedOut
        case .notInstalled:
            return .notInstalled
        case .failed(let message):
            return .unavailable(message)
        case .connected:
            guard snapshot.isChatGPTAccount else { return .signedOut }
            if let preferred = snapshot.preferredModelID,
                snapshot.models.contains(where: { $0.id == preferred })
            {
                return .ready(model: preferred)
            }
            if let model = snapshot.models.first(where: \.isDefault) ?? snapshot.models.first {
                return .ready(model: model.id)
            }
            return .unavailable(String(localized: "No Codex models available"))
        }
    }
}

enum LookTurnError: Equatable, Sendable {
    case unverifiedEndpoint
    case timedOut
    case incompleteReply
    case invalidImage
    case other(String)
}

struct LookCopyReceipt: Equatable, Identifiable, Sendable {
    let id: Int
    let text: String
    let copied: Bool

    var preview: String {
        LookSuggestion.cleaned(text, limit: 120)
    }
}

enum LookSuggestionsPhase: Equatable, Sendable {
    case loading
    case loaded([LookSuggestion])
    case failed(LookTurnError)
}

enum LookActPhase: Equatable, Sendable {
    case idle
    case running(actionTitle: String)
    case completed(actionTitle: String, reply: String, copies: [LookCopyReceipt])
    case failed(actionTitle: String, error: LookTurnError, copies: [LookCopyReceipt])
    case cancelled(actionTitle: String, copies: [LookCopyReceipt])

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    var copies: [LookCopyReceipt] {
        switch self {
        case .idle, .running: []
        case .completed(_, _, let copies), .failed(_, _, let copies), .cancelled(_, let copies):
            copies
        }
    }
}

enum LookPhase: Equatable, Sendable {
    case idle
    case needsPermission
    case noCodex(LookCodexReadiness)
    case capturing
    case captureFailed(String)
    case ready(suggestions: LookSuggestionsPhase, act: LookActPhase)

    var isActing: Bool {
        if case .ready(_, let act) = self { return act.isRunning }
        return false
    }

    var hidesActionSelection: Bool {
        if case .ready(_, let act) = self, act != .idle { return true }
        return false
    }
}

enum LookRow: Equatable, Identifiable, Sendable {
    case openScreenRecordingSettings
    case relaunchApp
    case openAISettings(LookCodexReadiness)
    case retryCapture(String)
    case customAction(String)
    case suggestion(Int, LookSuggestion)
    case loadingSuggestions
    case noSuggestions
    case suggestionsFailed(LookTurnError)

    var id: String {
        switch self {
        case .openScreenRecordingSettings: "permission-settings"
        case .relaunchApp: "permission-relaunch"
        case .openAISettings: "no-codex"
        case .retryCapture: "retry-capture"
        case .customAction: "custom-action"
        case .suggestion(let index, _): "suggestion-\(index)"
        case .loadingSuggestions: "loading-suggestions"
        case .noSuggestions: "no-suggestions"
        case .suggestionsFailed: "suggestions-failed"
        }
    }

    var isActivatable: Bool {
        switch self {
        case .openScreenRecordingSettings, .relaunchApp, .openAISettings, .retryCapture,
            .customAction, .suggestion:
            true
        case .loadingSuggestions, .noSuggestions, .suggestionsFailed:
            false
        }
    }

    static func rows(for phase: LookPhase, query: String) -> [Self] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        switch phase {
        case .idle, .capturing:
            return []
        case .needsPermission:
            return [.openScreenRecordingSettings, .relaunchApp]
        case .noCodex(let readiness):
            return [.openAISettings(readiness)]
        case .captureFailed(let message):
            return [.retryCapture(message)]
        case .ready(let suggestions, let act):
            guard act == .idle else { return [] }
            var result: [Self] = []
            if !trimmed.isEmpty {
                result.append(.customAction(trimmed))
            }
            switch suggestions {
            case .loading:
                if result.isEmpty { result.append(.loadingSuggestions) }
            case .loaded(let items):
                if items.isEmpty {
                    if result.isEmpty { result.append(.noSuggestions) }
                } else {
                    result.append(contentsOf: items.enumerated().map { .suggestion($0.offset, $0.element) })
                }
            case .failed(let error):
                if result.isEmpty { result.append(.suggestionsFailed(error)) }
            }
            return result
        }
    }
}
