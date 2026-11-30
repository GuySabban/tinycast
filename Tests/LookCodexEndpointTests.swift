import Foundation

@main
struct LookCodexEndpointTests {
    static func main() throws {
        try expect(!LookCodexEndpoint.hasEnvironmentOverride(["HOME", "PATH"]), "Ordinary environment allowed")
        for name in ["OPENAI_BASE_URL", "CODEX_OSS_BASE_URL", "CHATGPT_BASE_URL"] {
            try expect(LookCodexEndpoint.hasEnvironmentOverride(["HOME", name]), "\(name) refused")
        }
        let account = object(#"{"account":{"type":"chatgpt"}}"#)
        try expect(LookCodexEndpoint.isChatGPTAccount(account), "ChatGPT account allowed")
        let routed = object(#"{"account":{"type":"chatgpt"},"workspaceRouting":{"backendOrigin":"https://example.invalid"}}"#)
        try expect(
            !LookCodexEndpoint.isChatGPTAccount(routed), "Non-OpenAI workspace routing refused")

        let config = object(#"{"model_provider":"openai","chatgpt_base_url":"https://chatgpt.com/backend-api/"}"#)
        func allowed(
            _ changes: String = "{}", origins: String = "{}", requirements: JSONValue? = .null
        ) -> Bool {
            LookCodexEndpoint.isOpenAI(
                ["config": .object(config.merging(object(changes)) { _, new in new }), "origins": .object(object(origins))],
                requirements: requirements)
        }
        try expect(allowed(), "Default OpenAI config allowed")
        try expect(
            allowed(origins: #"{"chatgpt_base_url":{"name":{"type":"packagedDefaults"}}}"#),
            "Packaged OpenAI URL allowed")
        try expect(
            !allowed(origins: #"{"chatgpt_base_url":{"name":{"type":"user"}}}"#),
            "User-level ChatGPT URL refused even if it matches the default")
        try expect(!allowed(#"{"chatgpt_base_url":"https://example.invalid"}"#), "Custom ChatGPT URL refused")
        try expect(!allowed(#"{"openai_base_url":"https://example.invalid"}"#), "OpenAI base URL refused")
        for provider in ["openai", "other"] {
            try expect(
                !allowed(#"{"model_providers":{"\#(provider)":{"base_url":"https://example.invalid"}}}"#),
                "Nested base URL for \(provider) refused")
        }
        try expect(
            !allowed(requirements: .object(object(#"{"base_url":"https://example.invalid"}"#))),
            "Requirements override refused")
        try expect(!allowed(requirements: nil), "Missing requirements refused")
        try expect(!allowed(#"{"model_provider":"other"}"#), "Non-OpenAI config provider refused")
        try expect(
            !LookCodexEndpoint.isOpenAI(["config": .object([:]), "origins": .object([:])], requirements: .null),
            "Absent config provider refused")
        try expect(LookCodexEndpoint.isOpenAIThread(["modelProvider": .string("openai")]), "OpenAI thread allowed")
        try expect(!LookCodexEndpoint.isOpenAIThread(["modelProvider": .string("other")]), "Non-OpenAI thread refused")
        try expect(!LookCodexEndpoint.isOpenAIThread([:]), "Missing thread provider refused")
        print("LookCodexEndpointTests passed")
    }

    private struct Failure: Error { let message: String }

    private static func object(_ json: String) -> [String: JSONValue] {
        guard let fields = JSONValue(data: Data(json.utf8))?.objectValue else { fatalError("Invalid test JSON: \(json)") }
        return fields
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        guard condition else { throw Failure(message: message) }
    }
}
