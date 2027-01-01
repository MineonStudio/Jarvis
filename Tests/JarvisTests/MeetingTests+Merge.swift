import AVFoundation
import Foundation
@testable import Jarvis
import XCTest

extension MeetingTests {
    func testInsufficientBalanceIsQuotaAndBareBalanceIsNot() {
        let screenshot = AIAPIError.server(
            "Insufficient Balance (request_id: 6f26e052-8f08-47b0-a908-442d3ca847e4)"
        )
        XCTAssertEqual(MeetingMinutesError.classify(screenshot) as? MeetingMinutesError, .quota)
        XCTAssertEqual(
            MeetingMinutesError.classify(AIAPIError.server("余额不足")) as? MeetingMinutesError,
            .quota
        )
        XCTAssertEqual(
            MeetingMinutesError.classify(AIAPIError.server("HTTP 429")) as? MeetingMinutesError,
            .quota
        )
        let balance = AIAPIError.server("账户余额已更新")
        XCTAssertEqual(MeetingMinutesError.classify(balance) as? AIAPIError, balance)
        let englishBalance = AIAPIError.server("account balance updated")
        XCTAssertEqual(MeetingMinutesError.classify(englishBalance) as? AIAPIError, englishBalance)
    }

    func testCombiningWindowsJoinsPaidSummariesWithoutInventingText() {
        let segmentID = UUID()
        let firstEvidence = MeetingEvidence(segmentID: segmentID, startMs: 0, endMs: 1000, quote: "先做首版。")
        let secondEvidence = MeetingEvidence(segmentID: segmentID, startMs: 1000, endMs: 2000, quote: "下周三再看。")
        let todoID = UUID()
        let first = MeetingSummary(
            overview: "第一段概要",
            actionItems: [
                MeetingActionItem(id: todoID, task: "整理发布说明", evidence: [firstEvidence])
            ],
            points: [
                MeetingDiscussionPoint(
                    id: "P1",
                    title: "发布范围",
                    detail: "确认发布范围。",
                    evidence: [firstEvidence]
                )
            ]
        )
        let second = MeetingSummary(
            overview: "第二段概要",
            actionItems: [
                MeetingActionItem(task: "整理发布说明", evidence: [secondEvidence])
            ],
            points: [
                MeetingDiscussionPoint(
                    id: "P1",
                    title: "发布范围",
                    detail: "确认发布范围。",
                    evidence: [firstEvidence]
                ),
                MeetingDiscussionPoint(
                    id: "P2",
                    title: "回滚",
                    detail: "准备回滚。",
                    evidence: [secondEvidence]
                )
            ]
        )
        let blank = MeetingSummary(
            overview: "  ",
            actionItems: []
        )
        let repeated = MeetingSummary(
            overview: "第二段概要",
            actionItems: []
        )

        let combined = MeetingMinutesAlgorithm.combiningWindows([blank, first, second, repeated])

        XCTAssertEqual(combined?.overview, "第一段概要\n\n第二段概要")
        XCTAssertEqual(combined?.points.map(\.id), ["P1", "P2"])
        XCTAssertEqual(combined?.points.map(\.title), ["发布范围", "回滚"])
        XCTAssertEqual(combined?.points.map { $0.evidence.map(\.quote) }, [["先做首版。"], ["下周三再看。"]])
        XCTAssertEqual(combined?.points.first?.evidence.first?.startMs, 0)
        XCTAssertEqual(combined?.actionItems.map(\.id), [todoID])
        XCTAssertEqual(combined?.actionItems.map(\.task), ["整理发布说明"])
        XCTAssertNil(MeetingMinutesAlgorithm.combiningWindows([]))
        XCTAssertNil(MeetingMinutesAlgorithm.combiningWindows([blank]))
    }

    @MainActor
    func testMergeQuotaStitchesWindowsAndALaterRunStillCallsTheModel() async throws {
        let firstSegment = MeetingTranscriptSegment(
            startTime: 0,
            endTime: 1,
            speakerID: "S1",
            text: String(repeating: "议", count: 9000)
        )
        let secondSegment = MeetingTranscriptSegment(
            startTime: 1,
            endTime: 2,
            speakerID: "S1",
            text: String(repeating: "题", count: 9000)
        )
        let record = meetingRecord(title: "余额不足", segments: [firstSegment, secondSegment])
        let firstOverview = paddedSummary("第一段确认了发布范围。")
        let secondOverview = paddedSummary("第二段确认了回滚步骤。")
        let firstWindow = try minutesJSON(
            summary: firstOverview,
            points: [point("P1", "发布范围", "确认了发布范围。", evidence(firstSegment, quote: "议"))],
            todos: [todo("T1", "整理发布说明", owner: nil, due: nil, evidence: evidence(firstSegment, quote: "议"))]
        )
        let secondWindow = try minutesJSON(
            summary: secondOverview,
            points: [point("P1", "回滚", "准备回滚。", evidence(secondSegment, quote: "题"))],
            todos: [todo("T1", "整理发布说明", owner: nil, due: nil, evidence: evidence(secondSegment, quote: "题"))]
        )
        let box = LockedCheckpointBox()
        let failingAPI = MeetingTestAPI(
            summaryResponse: firstWindow,
            responsesByPromptFragment: [
                "第 1/2 段": firstWindow,
                "第 2/2 段": secondWindow
            ],
            failMergeWithServerMessage: "Insufficient Balance (request_id: test)"
        )
        let stitched = try await isolatedSummaryService(api: failingAPI).summarize(
            record: record,
            configuration: testSummaryConfiguration,
            onCheckpoint: { box.set($0) }
        )

        XCTAssertEqual(stitched.overview, "\(firstOverview)\n\n\(secondOverview)")
        XCTAssertEqual(stitched.points.map(\.id), ["P1", "P2"])
        XCTAssertEqual(stitched.points.map(\.title), ["发布范围", "回滚"])
        XCTAssertEqual(stitched.points.map { $0.evidence.map(\.quote) }, [["议"], ["题"]])
        XCTAssertEqual(stitched.actionItems.map(\.task), ["整理发布说明"])
        let failingPrompts = await failingAPI.receivedUserPrompts
        XCTAssertTrue(failingPrompts.contains { $0.contains("第 1/2 段") })
        XCTAssertTrue(failingPrompts.contains { $0.contains("第 2/2 段") })
        XCTAssertEqual(failingPrompts.filter { $0.contains("请合并成一份") }.count, 1)

        let saved = try XCTUnwrap(
            box.checkpoints.last { $0.finishedSummary == nil && $0.windowSummaries?.count == 2 }
        )
        let mergedOverview = paddedSummary("模型把两段合并成一份纪要。")
        let retryAPI = try MeetingTestAPI(
            summaryResponse: minutesJSON(summary: mergedOverview)
        )
        let merged = try await isolatedSummaryService(api: retryAPI).summarize(
            record: record,
            configuration: testSummaryConfiguration,
            checkpoint: saved
        )

        XCTAssertEqual(merged.overview, mergedOverview)
        let retryPrompts = await retryAPI.receivedUserPrompts
        XCTAssertEqual(retryPrompts.count, 1)
        XCTAssertTrue(retryPrompts[0].contains("请合并成一份"))
        XCTAssertFalse(retryPrompts[0].contains("逐字稿每一行"))
        XCTAssertFalse(retryPrompts[0].contains("第 1/2 段"))
    }

    @MainActor
    func testSingleChunkInsufficientBalanceDoesNotInventMinutes() async {
        let record = meetingRecord(
            title: "短会额度",
            segments: [
                MeetingTranscriptSegment(startTime: 0, endTime: 1, speakerID: "S1", text: "今天确认了发布范围。")
            ]
        )
        let api = MeetingTestAPI(
            summaryResponse: #"{"summary":"不应该被采用","points":[],"todos":[]}"#,
            failAllWithServerMessage: "Insufficient Balance (request_id: test)"
        )

        do {
            _ = try await MeetingSummaryService(api: api).summarize(
                record: record,
                configuration: testSummaryConfiguration
            )
            XCTFail("单段额度不足不应生成纪要")
        } catch let error as MeetingMinutesError {
            XCTAssertEqual(error, .quota)
            XCTAssertEqual(error.errorDescription, "AI 服务额度不足。逐字稿已保留，可以稍后重试。")
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    @MainActor
    func testMergeNetworkOrSchemaFailureDoesNotStitchWindows() async throws {
        let record = meetingRecord(
            title: "合并失败",
            segments: [
                MeetingTranscriptSegment(startTime: 0, endTime: 1, speakerID: "S1", text: String(repeating: "议", count: 9000)),
                MeetingTranscriptSegment(startTime: 1, endTime: 2, speakerID: "S1", text: String(repeating: "题", count: 9000))
            ]
        )
        let window = try minutesJSON(summary: paddedSummary("这一段确认了发布范围。"))
        let networkAPI = MeetingTestAPI(
            summaryResponse: window,
            failMergeWithURLError: true
        )

        do {
            _ = try await isolatedSummaryService(api: networkAPI).summarize(
                record: record,
                configuration: testSummaryConfiguration
            )
            XCTFail("网络失败不应拼接分段纪要")
        } catch let error as MeetingMinutesError {
            XCTAssertEqual(error, .network)
        } catch {
            XCTFail("unexpected error \(error)")
        }

        let schemaAPI = MeetingTestAPI(
            summaryResponse: "不是 JSON",
            scriptedResponses: [window, window, "不是 JSON", "还是不是"]
        )
        do {
            _ = try await isolatedSummaryService(api: schemaAPI).summarize(
                record: record,
                configuration: testSummaryConfiguration
            )
            XCTFail("格式失败不应拼接分段纪要")
        } catch let error as MeetingMinutesError {
            XCTAssertEqual(error, .schemaRejected)
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }
}
