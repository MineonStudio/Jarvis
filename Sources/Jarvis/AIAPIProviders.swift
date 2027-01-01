import Foundation

enum AIAPIProvider: String, CaseIterable, Hashable, Identifiable, Sendable {
    case openAI = "openai"
    case deepSeek = "deepseek"
    case xAI = "xai"
    case openRouter = "openrouter"
    case moonshot
    case zhipu
    case custom

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .openAI: "OpenAI"
        case .deepSeek: "DeepSeek"
        case .xAI: "xAI"
        case .openRouter: "OpenRouter"
        case .moonshot: "Kimi"
        case .zhipu: "智谱 AI"
        case .custom: "自定义"
        }
    }

    var brandIconResource: (name: String, fileExtension: String)? {
        switch self {
        case .openAI: ("gpt", "svg")
        case .deepSeek: ("deepseek", "svg")
        case .xAI: ("xai", "png")
        case .openRouter: ("openrouter", "svg")
        case .moonshot: ("kimi", "png")
        case .zhipu: ("zai", "svg")
        case .custom: nil
        }
    }

    var baseURLs: [String] {
        switch self {
        case .openAI:
            ["https://api.openai.com/v1"]
        case .deepSeek:
            ["https://api.deepseek.com"]
        case .xAI:
            ["https://api.x.ai/v1"]
        case .openRouter:
            ["https://openrouter.ai/api/v1"]
        case .moonshot:
            [
                "https://api.moonshot.cn/v1",
                "https://api.moonshot.ai/v1"
            ]
        case .zhipu:
            [
                "https://open.bigmodel.cn/api/paas/v4",
                "https://api.z.ai/api/paas/v4"
            ]
        case .custom:
            []
        }
    }

    var defaultBaseURL: String {
        baseURLs.first ?? ""
    }

    /// Provider-specific paths when a user enters only the API host.
    var chatCompletionsPath: String {
        switch self {
        case .deepSeek: "/chat/completions"
        case .openRouter: "/api/v1/chat/completions"
        default: "/v1/chat/completions"
        }
    }

    private static let hostMatchers: [(Self, String)] = [
        (.deepSeek, "deepseek"),
        (.openRouter, "openrouter"),
        (.moonshot, "moonshot"),
        (.zhipu, "bigmodel.cn"),
        (.zhipu, "z.ai"),
        (.xAI, "x.ai")
    ]

    static func detect(endpoint: String) -> Self {
        let host = URL(string: endpoint.trimmingCharacters(in: .whitespacesAndNewlines))?
            .host?.lowercased() ?? ""
        return hostMatchers.first { hostMatches(host, pattern: $0.1) }?.0
            ?? (hostMatches(host, pattern: "openai") ? .openAI : .custom)
    }

    /// 改进 #5：主机匹配必须认域名边界。以前用 `contains` 子串匹配，
    /// `evil-deepseek.com` 会被误判成 DeepSeek（进而用错请求路径/默认地址）。
    /// 现在只认四种：相等（`x.ai`）、开头（`deepseek.com`）、结尾（`api.moonshot`）、
    /// 中间（`api.deepseek.com`）。
    private static func hostMatches(_ host: String, pattern: String) -> Bool {
        host == pattern
            || host.hasPrefix(pattern + ".")
            || host.hasSuffix("." + pattern)
            || host.contains("." + pattern + ".")
    }
}
