import AVFoundation
import Foundation
@testable import Jarvis
import XCTest

extension MeetingTests {
    func testMinutesKeepsExactQuotesAndDropsRewrittenOnes() async throws {
        let segment = MeetingTranscriptSegment(
            startTime: 1,
            endTime: 3,
            speakerID: "S1",
            text: "埋点由客户端上报。"
        )
        let summaryText = paddedSummary("埋点由客户端上报。")
        let response = try minutesJSON(
            summary: summaryText,
            points: [
                point("P1", "客户端上报", "埋点由客户端上报。", evidence(segment, quote: "埋点由客户端上报。")),
                point("P2", "编造", "这里不是原句", evidence(segment, quote: "这里不是原句"))
            ]
        )
        let summary = try await MeetingSummaryService(
            api: MeetingTestAPI(summaryResponse: response)
        ).summarize(
            record: meetingRecord(title: "埋点", segments: [segment]),
            configuration: testSummaryConfiguration
        )

        XCTAssertEqual(summary.points.map(\.id), ["P1"])
        XCTAssertEqual(summary.points.first?.evidence.first?.quote, "埋点由客户端上报。")
        XCTAssertEqual(summary.overview, summaryText)
    }

    func testMinutesClearsInventedOwnersAndSpokenDueDates() async throws {
        let segment = MeetingTranscriptSegment(
            startTime: 0,
            endTime: 2,
            speakerID: "S1",
            text: "文档我待会发你。"
        )
        let response = try minutesJSON(
            summary: paddedSummary("会后发送埋点文档。"),
            todos: [
                todo(
                    "T1",
                    "把埋点文档发给开发",
                    owner: "丁鹏华",
                    due: "待会",
                    evidence: evidence(segment, quote: "文档我待会发你。")
                ),
                todo(
                    "T2",
                    "由说话人 1 发送文档",
                    owner: "说话人 1",
                    due: "周五",
                    evidence: evidence(segment, quote: "文档我待会发你。")
                )
            ]
        )
        let record = try MeetingRecord(
            title: "待办",
            createdAt: XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 6, hour: 12))),
            audioFileName: "meeting.m4a",
            speakers: [MeetingSpeaker(id: "S1", name: "说话人 1", colorIndex: 0)],
            transcript: [segment]
        )
        let summary = try await MeetingSummaryService(
            api: MeetingTestAPI(summaryResponse: response)
        ).summarize(
            record: record,
            configuration: testSummaryConfiguration
        )

        XCTAssertEqual(summary.actionItems.map(\.owner), ["", "说话人 1"])
        XCTAssertEqual(summary.actionItems.map(\.ownerMissing), ["未指定", nil])
        XCTAssertEqual(summary.actionItems.map(\.dueDate), ["", "2026-11-06"])
        XCTAssertEqual(summary.actionItems.map(\.dueMissing), ["未提及", nil])
        XCTAssertEqual(summary.actionItems.map(\.ownerLabel), ["未指定", "说话人 1"])
        XCTAssertEqual(summary.actionItems.map(\.dueLabel), ["未提及", "2026-11-06"])
    }

    func testRelativeDueDateBecomesConcreteDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        calendar.locale = Locale(identifier: "zh_CN")
        let meetingDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 7, hour: 12)))
        let segment = MeetingTranscriptSegment(
            startTime: 0,
            endTime: 2,
            speakerID: "S1",
            text: "下周三前给设计图。"
        )
        let draft = MeetingMinutesAlgorithm.DraftMinutes(
            summary: paddedSummary("设计图下周三给。"),
            points: [],
            todos: [
                MeetingMinutesAlgorithm.DraftTodo(
                    id: "T1",
                    task: "提供设计图",
                    owner: nil,
                    due: "下周三",
                    evidence: [
                        MeetingMinutesAlgorithm.DraftEvidence(
                            segmentID: segment.id.uuidString,
                            startMs: 0,
                            endMs: 2000,
                            quote: "下周三前给设计图。"
                        )
                    ]
                )
            ]
        )
        let result = MeetingMinutesAlgorithm.validate(
            draft,
            transcript: [segment],
            speakers: [MeetingSpeaker(id: "S1", name: "说话人 1", colorIndex: 0)],
            meetingDate: meetingDate,
            calendar: calendar
        )
        XCTAssertEqual(
            result.summary.actionItems.first?.dueDate,
            "2026-10-14"
        )
    }

    func testRegenerationKeepsEditedOverviewCompletedTodos() {
        let segmentID = UUID()
        let evidence = MeetingEvidence(segmentID: segmentID, startMs: 0, endMs: 1000, quote: "原文")
        let generated = MeetingSummary(
            overview: paddedSummary("新概要"),
            actionItems: [
                MeetingActionItem(task: "发送文档", owner: "说话人 1", dueDate: "", evidence: [evidence])
            ],
            points: [
                MeetingDiscussionPoint(id: "P1", title: "新要点", detail: "新说明", evidence: [evidence])
            ]
        )
        var previous = generated
        previous.overview = "我改过的概要"
        previous.overviewIsUserEdited = true
        previous.points[0].title = "我改过的要点"
        previous.points[0].isUserEdited = true
        previous.actionItems[0].isCompleted = true

        let merged = MeetingMinutesAlgorithm.merging(generated, preserving: previous)
        XCTAssertEqual(merged.overview, "我改过的概要")
        XCTAssertEqual(merged.points.first?.title, "我改过的要点")
        XCTAssertTrue(merged.actionItems.first?.isCompleted == true)
    }

    func testMinutesRetriesOnceAfterInvalidJSON() async throws {
        let segment = MeetingTranscriptSegment(startTime: 0, endTime: 1, speakerID: "S1", text: "先做首版。")
        let valid = try minutesJSON(
            summary: paddedSummary("先做首版。"),
            points: [point("P1", "先做首版", "", evidence(segment, quote: "先做首版。"))]
        )
        let api = MeetingTestAPI(
            summaryResponse: valid,
            scriptedResponses: ["不是 JSON", valid]
        )
        let summary = try await MeetingSummaryService(api: api).summarize(
            record: meetingRecord(title: "重试", segments: [segment]),
            configuration: testSummaryConfiguration
        )
        XCTAssertEqual(summary.points.map(\.title), ["先做首版"])
        let count = await api.receivedOptions.count
        XCTAssertEqual(count, 2)
    }

    func testMinutesDoesNotPublishPartialResultAfterSecondFailure() async throws {
        let segment = MeetingTranscriptSegment(startTime: 0, endTime: 1, speakerID: "S1", text: "先做首版。")
        let api = MeetingTestAPI(
            summaryResponse: "不会用到",
            scriptedResponses: ["不是 JSON", "还是不是"]
        )
        do {
            _ = try await MeetingSummaryService(api: api).summarize(
                record: meetingRecord(title: "失败", segments: [segment]),
                configuration: testSummaryConfiguration
            )
            XCTFail("第二次仍不合格时不应该返回纪要")
        } catch let error as MeetingMinutesError {
            XCTAssertEqual(error, .schemaRejected)
        }
        let count = await api.receivedOptions.count
        XCTAssertEqual(count, 2)
    }
}
