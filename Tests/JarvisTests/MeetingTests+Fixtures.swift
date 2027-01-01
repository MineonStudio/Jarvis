import AVFoundation
import Foundation
@testable import Jarvis
import XCTest

/// A service whose context budget starts from the default: the split of a transcript must
/// not depend on what another run, or another test, has already learned about a model.
func isolatedSummaryService(api: any AITextCompletionAPI) -> MeetingSummaryService {
    var service = MeetingSummaryService(api: api)
    service.budgets = AIContextBudgetStore(
        defaults: UserDefaults(suiteName: "jarvis.tests.budget.\(UUID().uuidString)") ?? .standard
    )
    return service
}

let testSummaryConfiguration = AIAPIConfiguration(
    endpoint: "https://example.com/v1/chat/completions",
    model: "test",
    apiKey: "test-key"
)

actor MeetingTestAPI: AITextCompletionAPI {
    let summaryResponse: String
    var scriptedResponses: [String]
    var responsesByPromptFragment: [String: String]
    var failAllWithServerMessage: String?
    var failMergeWithServerMessage: String?
    var failMergeWithURLError = false
    private(set) var receivedConfiguration: AIAPIConfiguration?
    private(set) var receivedOptions: [AICompletionOptions] = []
    private(set) var receivedUserPrompts: [String] = []

    init(
        summaryResponse: String,
        scriptedResponses: [String] = [],
        responsesByPromptFragment: [String: String] = [:],
        failAllWithServerMessage: String? = nil,
        failMergeWithServerMessage: String? = nil,
        failMergeWithURLError: Bool = false
    ) {
        self.summaryResponse = summaryResponse
        self.scriptedResponses = scriptedResponses
        self.responsesByPromptFragment = responsesByPromptFragment
        self.failAllWithServerMessage = failAllWithServerMessage
        self.failMergeWithServerMessage = failMergeWithServerMessage
        self.failMergeWithURLError = failMergeWithURLError
    }

    func complete(
        systemPrompt _: String,
        userPrompt _: String,
        configuration: AIAPIConfiguration
    ) async throws -> String {
        try await complete(
            systemPrompt: "",
            userPrompt: "",
            configuration: configuration,
            options: .standardJSON
        )
    }

    func complete(
        systemPrompt _: String,
        userPrompt: String,
        configuration: AIAPIConfiguration,
        options: AICompletionOptions
    ) async throws -> String {
        receivedConfiguration = configuration
        receivedOptions.append(options)
        receivedUserPrompts.append(userPrompt)
        if let message = failAllWithServerMessage {
            throw AIAPIError.server(message)
        }
        if userPrompt.contains("请合并成一份") {
            if failMergeWithURLError {
                throw URLError(.cannotConnectToHost)
            }
            if let message = failMergeWithServerMessage {
                throw AIAPIError.server(message)
            }
        }
        if !scriptedResponses.isEmpty {
            return scriptedResponses.removeFirst()
        }
        for (fragment, response) in responsesByPromptFragment where userPrompt.contains(fragment) {
            return response
        }
        return summaryResponse
    }
}

final class LockedCheckpointBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: MeetingSummaryCheckpoint?
    private var history: [MeetingSummaryCheckpoint] = []

    var value: MeetingSummaryCheckpoint? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    var checkpoints: [MeetingSummaryCheckpoint] {
        lock.lock()
        defer { lock.unlock() }
        return history
    }

    func set(_ checkpoint: MeetingSummaryCheckpoint) {
        lock.lock()
        stored = checkpoint
        history.append(checkpoint)
        lock.unlock()
    }
}

extension MeetingTests {
    func paddedSummary(_ text: String) -> String {
        var value = text
        while value.count < 220 {
            value += "会上确认了这一安排。"
        }
        if value.count > 400 {
            value = String(value.prefix(400))
        }
        return value
    }

    func meetingRecord(
        title: String,
        segments: [MeetingTranscriptSegment],
        speakers: [MeetingSpeaker]? = nil
    ) -> MeetingRecord {
        MeetingRecord(
            title: title,
            audioFileName: "meeting-\(UUID().uuidString).m4a",
            speakers: speakers ?? [MeetingSpeaker(id: "S1", name: "说话人 1", colorIndex: 0)],
            transcript: segments
        )
    }

    func evidence(_ segment: MeetingTranscriptSegment, quote: String) -> [String: Any] {
        [
            "segment_id": segment.id.uuidString,
            "start_ms": Int(segment.startTime * 1000),
            "end_ms": Int(segment.endTime * 1000),
            "quote": quote
        ]
    }

    func point(
        _ id: String,
        _ title: String,
        _ detail: String,
        _ evidence: [String: Any]
    ) -> [String: Any] {
        ["id": id, "title": title, "detail": detail, "evidence": [evidence]]
    }

    func todo(
        _ id: String,
        _ task: String,
        owner: String?,
        due: String?,
        evidence: [String: Any]
    ) -> [String: Any] {
        [
            "id": id,
            "task": task,
            "owner": owner.map { $0 as Any } ?? NSNull(),
            "due": due.map { $0 as Any } ?? NSNull(),
            "evidence": [evidence]
        ]
    }

    func minutesJSON(
        summary: String,
        points: [[String: Any]] = [],
        todos: [[String: Any]] = []
    ) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: [
            "summary": summary,
            "points": points,
            "todos": todos
        ])
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }
}
