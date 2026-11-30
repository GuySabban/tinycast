import Foundation

enum LookCodexEndpoint {
    private static let origin = "https://chatgpt.com"
    private static let baseURL = origin + "/backend-api"

    static func hasEnvironmentOverride(_ names: some Sequence<String>) -> Bool {
        names.contains { key in
            key.hasSuffix("_BASE_URL") && ["OPENAI_", "CHATGPT_", "CODEX_"].contains { key.hasPrefix($0) }
        }
    }

    static func isChatGPTAccount(_ response: [String: JSONValue]) -> Bool {
        guard response["account"]?.objectValue?["type"] == .string("chatgpt") else { return false }
        guard let routing = response["workspaceRouting"], routing != .null else { return true }
        return routing.objectValue?["backendOrigin"] == .string(origin)
    }

    static func isOpenAI(_ response: [String: JSONValue], requirements: JSONValue?) -> Bool {
        guard var config = response["config"]?.objectValue,
            let origins = response["origins"]?.objectValue,
            config["model_provider"] == .string("openai"),
            let requirements, requirements == .null || requirements.objectValue != nil
        else { return false }
        if let base = config.removeValue(forKey: "chatgpt_base_url"), base != .null {
            if let declared = origins["chatgpt_base_url"] {
                guard declared.objectValue?["name"]?.objectValue?["type"] == .string("packagedDefaults"),
                    base == .string(baseURL) || base == .string(baseURL + "/")
                else { return false }
            } else if base != .string(baseURL + "/") {
                return false
            }
        }
        return permits(.object(config)) && permits(requirements)
    }

    static func isOpenAIThread(_ response: [String: JSONValue]) -> Bool {
        response["modelProvider"] == .string("openai")
    }

    private static func permits(_ value: JSONValue) -> Bool {
        switch value {
        case .object(let fields):
            guard fields["model_providers"]?.objectValue?["openai"].map({ $0 == .null }) != false else {
                return false
            }
            return fields.allSatisfy { key, value in
                value == .null || (!(key == "base_url" || key.hasSuffix("_base_url")) && permits(value))
            }
        case .array(let values): return values.allSatisfy(permits)
        default: return true
        }
    }
}
