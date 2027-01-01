import Foundation

enum MeetingMinutesError: LocalizedError, Equatable {
    case schemaRejected
    case network
    case quota
    case tooLong
    case stalled

    var errorDescription: String? {
        switch self {
        case .schemaRejected:
            "纪要格式连续两次不合格，没有写入半成品。逐字稿已保留，可以重试。"
        case .network:
            "生成纪要时网络不可用。逐字稿已保留，可以重试。"
        case .quota:
            "AI 服务额度不足。逐字稿已保留，可以稍后重试。"
        case .tooLong:
            "逐字稿过长，模型没有完成纪要。逐字稿已保留，可以重试。"
        case .stalled:
            "AI 服务长时间没有返回内容，已放弃这次请求。逐字稿已保留，可以重试。"
        }
    }

    static func classify(_ error: Error) -> Error {
        if error is CancellationError || error is MeetingMinutesError {
            return error
        }
        if let apiError = error as? AIAPIError, apiError.isStreamInterruption {
            return MeetingMinutesError.stalled
        }
        if error is URLError {
            return MeetingMinutesError.network
        }
        let description = error.localizedDescription
        // DeepSeek reports an empty account as "Insufficient Balance", not 429 or quota.
        // Bare "余额" or "balance" is not a billing refusal.
        if description.contains("429")
            || description.contains("额度")
            || description.contains("余额不足")
            || description.localizedCaseInsensitiveContains("insufficient balance")
            || description.localizedCaseInsensitiveContains("quota")
        {
            return MeetingMinutesError.quota
        }
        if description.localizedCaseInsensitiveContains("context")
            || description.contains("过长")
            || description.contains("maximum context")
        {
            return MeetingMinutesError.tooLong
        }
        return error
    }
}
