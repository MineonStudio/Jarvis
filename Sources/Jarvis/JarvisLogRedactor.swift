import CryptoKit
import Foundation

enum JarvisLogRedactor {
    private static let homeURL = FileManager.default.homeDirectoryForCurrentUser
    private static let applicationSupportURL = homeURL
        .appendingPathComponent("Library/Application Support", isDirectory: true)
        .standardizedFileURL
    private static let logURL = homeURL
        .appendingPathComponent("Library/Logs/Jarvis", isDirectory: true)
        .standardizedFileURL

    static func path(_ rawPath: String) -> String {
        let url = URL(fileURLWithPath: rawPath).standardizedFileURL
        let path = url.path

        if path == homeURL.path || path.hasPrefix(homeURL.path + "/") {
            let relative = String(path.dropFirst(homeURL.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if path.hasPrefix(applicationSupportURL.path + "/") || path.hasPrefix(logURL.path + "/") {
                return "~/\(relative)"
            }

            let extensionPart = url.pathExtension.isEmpty ? "" : ".\(url.pathExtension.lowercased())"
            return "<home-file>\(extensionPart)#\(shortHash(path))"
        }

        let extensionPart = url.pathExtension.isEmpty ? "" : ".\(url.pathExtension.lowercased())"
        return "<external-file>\(extensionPart)#\(shortHash(path))"
    }

    /// 一条脱敏规则。正则预先编译一次。
    ///
    /// 这里原本用 `replacingOccurrences(options: .regularExpression)`，那个 API 每次
    /// 调用都要现场编译正则，而脱敏在每条日志的每个字段上都会跑一遍——一条日志就是
    /// 六次编译。
    private struct TextRule {
        let regex: NSRegularExpression
        let replacement: String

        /// 模式写错时跳过这条规则，与 `replacingOccurrences` 的行为一致（它遇到无效
        /// 模式也是原样返回）。`LoggingTests` 逐条验证每个模式都还在生效。
        init?(_ pattern: String, _ replacement: String) {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            self.regex = regex
            self.replacement = replacement
        }
    }

    private static let textRules: [TextRule] = [
        TextRule(#"(?i)https?://[^\s]+"#, "<url>"),
        TextRule(#"(?i)\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b"#, "<email>"),
        TextRule(
            #"(?i)(?:api[_-]?key|access[_-]?token|auth(?:orization)?|bearer|secret|password|passwd|cookie|private[_-]?key)\s*[:=]\s*[^\s,;]+"#,
            "<credential>"
        ),
        TextRule(#"(?:/Users/[^\s]+|/private/var/[^\s]+|/var/folders/[^\s]+)"#, "<path>"),
        TextRule(#"\b(?:eyJ[A-Za-z0-9_-]{10,}\.){2}[A-Za-z0-9_-]{10,}\b"#, "<jwt>"),
        TextRule(#"\b[A-Za-z0-9_-]{32,}\b"#, "<opaque>")
    ].compactMap { $0 }

    static func text(_ value: String) -> String {
        var result = value
        for rule in textRules {
            result = rule.regex.stringByReplacingMatches(
                in: result,
                range: NSRange(result.startIndex..., in: result),
                withTemplate: rule.replacement
            )
        }
        return result
    }

    static func fields(_ fields: [String: String]) -> [String: String] {
        fields.reduce(into: [:]) { result, entry in
            let key = entry.key.lowercased()
            if ["clipboard", "clipboardtext", "content", "message", "payload", "preview", "text"].contains(where: key.contains) {
                result[entry.key] = "<redacted>"
            } else if key.contains("path") || key.contains("filename") {
                result[entry.key] = path(entry.value)
            } else {
                result[entry.key] = text(entry.value)
            }
        }
    }

    private static func shortHash(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }
}
