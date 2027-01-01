import AVFoundation
import Foundation
@testable import Jarvis
import XCTest

extension MeetingTests {
    func testSummaryServiceKeepsALongOverviewAfterOneRetry() async throws {
        let segment = MeetingTranscriptSegment(startTime: 0, endTime: 1, speakerID: "S1", text: "请完整保留。")
        let longOverview = String(repeating: "完整结论。", count: 90)
        let response = try minutesJSON(summary: longOverview)
        let api = MeetingTestAPI(summaryResponse: response)
        let summary = try await MeetingSummaryService(api: api).summarize(
            record: meetingRecord(title: "完整输出", segments: [segment]),
            configuration: testSummaryConfiguration
        )
        XCTAssertEqual(summary.overview, longOverview)
        let count = await api.receivedOptions.count
        XCTAssertEqual(count, 2)
    }

    func testSummaryServiceChunksLongTranscriptBeforeMerging() async throws {
        let response = try minutesJSON(summary: paddedSummary("已合并长会议摘要"))
        let record = meetingRecord(
            title: "长会",
            segments: [
                MeetingTranscriptSegment(
                    startTime: 0,
                    endTime: 1,
                    speakerID: "S1",
                    text: String(repeating: "这是一段需要被分段处理的会议内容。", count: 900)
                )
            ]
        )
        let api = MeetingTestAPI(summaryResponse: response)
        let summary = try await MeetingSummaryService(api: api).summarize(
            record: record,
            configuration: testSummaryConfiguration
        )
        XCTAssertEqual(summary.overview, paddedSummary("已合并长会议摘要"))
        let tasks = await api.receivedOptions.map(\.task)
        XCTAssertGreaterThan(tasks.count, 1)
        XCTAssertTrue(tasks.allSatisfy { $0 == AICompletionOptions.meetingSummary.task })
    }

    func testSummaryServiceResumesFinishedCheckpointWithoutAnotherCall() async throws {
        let response = try minutesJSON(summary: paddedSummary("从检查点继续生成"))
        let segment = MeetingTranscriptSegment(startTime: 0, endTime: 1, speakerID: "S1", text: "保留后继续。")
        let record = meetingRecord(title: "断点", segments: [segment])
        let firstAPI = MeetingTestAPI(summaryResponse: response)
        let checkpointBox = LockedCheckpointBox()
        _ = try await MeetingSummaryService(api: firstAPI).summarize(
            record: record,
            configuration: testSummaryConfiguration,
            onCheckpoint: { checkpointBox.set($0) }
        )
        let checkpoint = try XCTUnwrap(checkpointBox.value)
        let resumedAPI = MeetingTestAPI(summaryResponse: response)
        let resumed = try await MeetingSummaryService(api: resumedAPI).summarize(
            record: record,
            configuration: testSummaryConfiguration,
            checkpoint: checkpoint
        )
        XCTAssertEqual(resumed.overview, paddedSummary("从检查点继续生成"))
        let count = await resumedAPI.receivedOptions.count
        XCTAssertEqual(count, 0)
    }

    func testSummaryServiceForwardsConfiguredAPIEndpointModelAndKey() async throws {
        let segment = MeetingTranscriptSegment(startTime: 0, endTime: 1, speakerID: "S1", text: "请使用设置里的接口。")
        let api = try MeetingTestAPI(
            summaryResponse: minutesJSON(summary: paddedSummary("配置生效"))
        )
        let configuration = AIAPIConfiguration(
            endpoint: "https://configured.example/v1/chat/completions",
            model: "configured-model",
            apiKey: "configured-secret"
        )
        _ = try await MeetingSummaryService(api: api).summarize(
            record: meetingRecord(title: "配置", segments: [segment]),
            configuration: configuration
        )
        let received = await api.receivedConfiguration
        XCTAssertEqual(received, configuration)
        let tasks = await api.receivedOptions.map(\.task)
        XCTAssertEqual(tasks, [AICompletionOptions.meetingSummary.task])
    }

    func testSummaryServiceExtractsJSONEmbeddedInMarkdown() {
        let raw = """
        这是说明
        ```json
        {"summary":"已提取","points":[],"todos":[]}
        ```
        """
        XCTAssertEqual(
            MeetingSummaryService.extractJSONObject(raw),
            #"{"summary":"已提取","points":[],"todos":[]}"#
        )
    }

    func testMarkdownExportIncludesEvidenceAndSpeakerNames() {
        let segment = MeetingTranscriptSegment(startTime: 12, endTime: 14, speakerID: "S1", text: "先做首版。")
        let record = MeetingRecord(
            title: "导出",
            audioFileName: "meeting.m4a",
            speakers: [MeetingSpeaker(id: "S1", name: "说话人 1", colorIndex: 0)],
            transcript: [segment],
            summary: MeetingSummary(
                overview: "先做首版。",
                actionItems: [
                    MeetingActionItem(
                        task: "完成首版",
                        evidence: [
                            MeetingEvidence(
                                segmentID: segment.id,
                                startMs: 12000,
                                endMs: 14000,
                                quote: "先做首版。"
                            )
                        ],
                        ownerMissing: "未指定",
                        dueMissing: "未提及"
                    )
                ],
                points: [
                    MeetingDiscussionPoint(
                        id: "P1",
                        title: "先做首版",
                        detail: "会上确认先做首版。",
                        evidence: [
                            MeetingEvidence(
                                segmentID: segment.id,
                                startMs: 12000,
                                endMs: 14000,
                                quote: "先做首版。"
                            )
                        ]
                    )
                ]
            )
        )
        let markdown = record.markdownDocument()
        XCTAssertTrue(markdown.contains("## 概要"))
        XCTAssertTrue(markdown.contains("## 讨论要点"))
        XCTAssertTrue(markdown.contains("## 待办"))
        XCTAssertTrue(markdown.contains("负责人：未指定"))
        XCTAssertTrue(markdown.contains("期限：未提及"))
        XCTAssertTrue(markdown.contains("出处"))
        XCTAssertTrue(markdown.contains("说话人 1"))
        XCTAssertTrue(record.plainTranscriptDocument().contains("先做首版。"))
        XCTAssertFalse(MeetingExport.pdfData(for: record).isEmpty)
    }

    @MainActor
    func testShortSummaryUsesAnIndeterminateProgressWhileTheRequestRuns() async throws {
        let segment = MeetingTranscriptSegment(
            startTime: 0,
            endTime: 1,
            speakerID: "S1",
            text: "今天确认了发布范围。"
        )
        let record = MeetingRecord(
            title: "短会",
            audioFileName: "meeting-\(UUID().uuidString).m4a",
            speakers: [MeetingSpeaker(id: "S1", name: "主持人", colorIndex: 0)],
            transcript: [segment]
        )
        var progressValues: [Double?] = []
        _ = try await MeetingSummaryService(
            api: MeetingTestAPI(
                summaryResponse: #"{"overview":"确认了发布范围","keyPoints":[],"decisions":[],"actionItems":[],"openQuestions":[]}"#
            )
        ).summarize(
            record: record,
            configuration: AIAPIConfiguration(
                endpoint: "https://example.com/v1/chat/completions",
                model: "test",
                apiKey: "test-key"
            ),
            onProgress: { progressValues.append($0) }
        )

        XCTAssertTrue(progressValues.contains(nil))
        XCTAssertFalse(progressValues.contains { $0 == 0.96 })
    }

    @MainActor
    func testLongSummaryProgressAdvancesAndDoesNotStickAtNinetySix() async throws {
        let segment = MeetingTranscriptSegment(
            startTime: 0,
            endTime: 1,
            speakerID: "S1",
            text: String(repeating: "这是一段需要被分段处理的会议内容。", count: 900)
        )
        let record = MeetingRecord(
            title: "长会进度",
            audioFileName: "meeting-\(UUID().uuidString).m4a",
            speakers: [MeetingSpeaker(id: "S1", name: "说话人 1", colorIndex: 0)],
            transcript: [segment]
        )
        var progressValues: [Double?] = []
        _ = try await MeetingSummaryService(
            api: MeetingTestAPI(
                summaryResponse: #"{"overview":"已合并长会议摘要","keyPoints":[],"decisions":[],"actionItems":[],"openQuestions":[]}"#
            )
        ).summarize(
            record: record,
            configuration: AIAPIConfiguration(
                endpoint: "https://example.com/v1/chat/completions",
                model: "test",
                apiKey: "test-key"
            ),
            onProgress: { progressValues.append($0) }
        )

        let numeric = progressValues.compactMap(\.self)
        XCTAssertGreaterThan(numeric.count, 1)
        XCTAssertFalse(numeric.contains { abs($0 - 0.96) < 0.0001 })
        XCTAssertLessThan(numeric.last ?? 1, 1)
        for pair in zip(numeric, numeric.dropFirst()) {
            XCTAssertGreaterThanOrEqual(pair.1 + 0.0001, pair.0)
        }
    }
}
