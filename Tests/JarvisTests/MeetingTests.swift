import AVFoundation
import Foundation
@testable import Jarvis
import XCTest

final class MeetingTests: XCTestCase {
    func testMeetingDefaultTitleAndLegacyTitleDetection() throws {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = .current
        components.year = 2026
        components.month = 9
        components.day = 14
        components.hour = 15
        components.minute = 0
        let createdAt = try XCTUnwrap(components.date)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = .current
        formatter.dateFormat = "M月d日 HH:mm"

        XCTAssertEqual(MeetingRecord.defaultTitle, "未命名会议")
        XCTAssertTrue(
            MeetingRecord.isLegacyGeneratedTitle(
                "会议 · \(formatter.string(from: createdAt))",
                createdAt: createdAt
            )
        )
        XCTAssertFalse(
            MeetingRecord.isLegacyGeneratedTitle(
                "产品评审",
                createdAt: createdAt
            )
        )
    }

    func testInterruptedLaunchRecoveryMarksInFlightRecordsRetryable() {
        var recording = MeetingRecord(
            title: "录音中",
            audioFileName: "meeting-\(UUID().uuidString).m4a",
            status: .recording
        )
        recording.applyInterruptedLaunchRecovery()
        XCTAssertEqual(recording.status, .failed)
        XCTAssertTrue(recording.canRetryProcessing)
        XCTAssertEqual(recording.interruptedRecording, true)
        XCTAssertEqual(
            recording.errorMessage,
            "录音未正常结束，已保留约 00:00。可以手动继续处理，不会自动开始转写。"
        )

        var transcribing = MeetingRecord(
            title: "转写中",
            audioFileName: "meeting-\(UUID().uuidString).m4a",
            status: .transcribing
        )
        transcribing.applyInterruptedLaunchRecovery()
        XCTAssertEqual(transcribing.status, .failed)
        XCTAssertTrue(transcribing.canRetryProcessing)

        var summarizing = MeetingRecord(
            title: "总结中",
            audioFileName: "meeting-\(UUID().uuidString).m4a",
            status: .summarizing,
            transcript: [
                MeetingTranscriptSegment(startTime: 0, endTime: 1, speakerID: "S1", text: "你好")
            ]
        )
        summarizing.applyInterruptedLaunchRecovery()
        XCTAssertEqual(summarizing.status, .summaryFailed)
        XCTAssertTrue(summarizing.canRetryProcessing)
        XCTAssertEqual(
            summarizing.errorMessage,
            "总结中断，已保留逐字稿，可重新生成纪要"
        )
    }

    func testRepositoryPersistsMeetingAndAudioURLIsSandboxed() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-meeting-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let repository = MeetingRepository(directoryURL: directory)
        let record = MeetingRecord(
            title: "产品评审",
            audioFileName: "meeting-\(UUID().uuidString).m4a"
        )

        try repository.save(record)

        let sourceURL = try repository.audioURL(for: record)
        XCTAssertTrue(FileManager.default.createFile(atPath: sourceURL.path, contents: Data([0x01, 0x02])))

        let loaded = repository.load()
        XCTAssertEqual(loaded.records, [record])
        XCTAssertFalse(loaded.isReadOnly)
        XCTAssertEqual(sourceURL.lastPathComponent, record.audioFileName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: directory
                    .appendingPathComponent("Meetings/Records/\(record.id.uuidString).json")
                    .path
            )
        )
    }

    func testRepositoryStoresTranscriptSeparatelyAndKeepsListMetadataLight() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-meeting-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let repository = MeetingRepository(directoryURL: directory)
        let record = MeetingRecord(
            title: "需求评审",
            audioFileName: "meeting-\(UUID().uuidString).m4a",
            speakers: [MeetingSpeaker(id: "S1", name: "主持人", colorIndex: 0)],
            transcript: [
                MeetingTranscriptSegment(startTime: 0, endTime: 2, speakerID: "S1", text: "先确认范围。")
            ],
            summary: MeetingSummary(
                overview: "确认范围",
                actionItems: [],
                points: [
                    MeetingDiscussionPoint(id: "P1", title: "范围已对齐", detail: "", evidence: [])
                ]
            )
        )
        try repository.save(record)

        let loaded = repository.load()
        XCTAssertEqual(loaded.records.first?.id, record.id)
        XCTAssertEqual(loaded.records.first?.title, "需求评审")
        XCTAssertEqual(loaded.records.first?.transcript, [])
        XCTAssertNil(loaded.records.first?.summary)

        let detail = try XCTUnwrap(repository.loadDetail(for: record.id))
        XCTAssertEqual(detail.transcript.first?.text, "先确认范围。")
        XCTAssertEqual(detail.summary?.overview, "确认范围")
        XCTAssertTrue(repository.detailMatchesSearch(for: record.id, query: "先确认"))
        XCTAssertTrue(repository.detailMatchesSearch(for: record.id, query: "范围已对齐"))
        XCTAssertFalse(repository.detailMatchesSearch(for: record.id, query: "不存在的词"))

        var titleOnly = loaded.records[0]
        titleOnly.title = "改名后的评审"
        try repository.save(titleOnly)
        XCTAssertEqual(repository.loadDetail(for: record.id)?.transcript.first?.text, "先确认范围。")
    }

    func testMeetingMarkdownIncludesSummaryAndTranscript() throws {
        let record = try MeetingRecord(
            title: "周会",
            createdAt: XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 6, hour: 12))),
            audioFileName: "meeting-\(UUID().uuidString).m4a",
            speakers: [MeetingSpeaker(id: "S1", name: "小王", colorIndex: 0)],
            transcript: [
                MeetingTranscriptSegment(startTime: 65, endTime: 70, speakerID: "S1", text: "周五前给方案。")
            ],
            summary: MeetingSummary(
                overview: "本周给出方案",
                actionItems: [MeetingActionItem(task: "整理接口", owner: "小王", dueDate: "周五")],
                points: [
                    MeetingDiscussionPoint(id: "P1", title: "先做录音", detail: "", evidence: []),
                    MeetingDiscussionPoint(
                        id: "P2",
                        title: "是否采集系统音频",
                        detail: "需要接口清单",
                        evidence: []
                    )
                ]
            )
        )
        let markdown = record.markdownDocument()
        XCTAssertTrue(markdown.contains("# 周会"))
        XCTAssertTrue(markdown.contains("- 说话人：小王"))
        XCTAssertTrue(markdown.contains("## 概要"))
        XCTAssertTrue(markdown.contains("本周给出方案"))
        XCTAssertTrue(markdown.contains("## 讨论要点"))
        XCTAssertTrue(markdown.contains("先做录音"))
        XCTAssertTrue(markdown.contains("是否采集系统音频"))
        XCTAssertTrue(markdown.contains("需要接口清单"))
        XCTAssertTrue(markdown.contains("## 待办"))
        XCTAssertTrue(markdown.contains("整理接口"))
        XCTAssertTrue(markdown.contains("负责人：小王"))
        XCTAssertTrue(markdown.contains("期限：2026-11-06"))
        XCTAssertTrue(markdown.contains("**小王** 01:05"))
        XCTAssertTrue(markdown.contains("周五前给方案。"))

        let conciseMarkdown = record.markdownDocument(includeTranscript: false)
        XCTAssertTrue(conciseMarkdown.contains("## 概要"))
        XCTAssertTrue(conciseMarkdown.contains("## 待办"))
        XCTAssertFalse(conciseMarkdown.contains("## 逐字稿"))
        XCTAssertFalse(conciseMarkdown.contains("周五前给方案。"))
    }

    func testRepositoryRejectsPathTraversalAudioName() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-meeting-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let repository = MeetingRepository(directoryURL: directory)
        let invalidRecord = MeetingRecord(title: "无效", audioFileName: "../outside.m4a")

        XCTAssertThrowsError(try repository.audioURL(for: invalidRecord)) { error in
            XCTAssertEqual(error as? MeetingRepositoryError, .invalidAudioFileName)
        }
    }

    func testRepositoryResolvesAndDeletesAllMeetingAudioTracks() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-meeting-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let repository = MeetingRepository(directoryURL: directory)
        let id = UUID()
        let urls = repository.recordingURLs(for: id)
        let record = MeetingRecord(
            id: id,
            title: "双轨录音",
            audioFileName: urls.mixed.lastPathComponent,
            microphoneAudioFileName: urls.microphone.lastPathComponent,
            systemAudioFileName: urls.system.lastPathComponent
        )
        try repository.save(record)

        let recordingsDirectory = urls.microphone.deletingLastPathComponent()
        let chunkURL = recordingsDirectory.appendingPathComponent(
            MeetingAudioChunkFile.microphoneName(meetingID: id, index: 0)
        )
        let strayURL = recordingsDirectory.appendingPathComponent("meeting-\(id.uuidString).notes.txt")
        for url in [urls.mixed, urls.microphone, urls.system, urls.systemCompressed, chunkURL, strayURL] {
            XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: Data([0x01])))
        }
        XCTAssertEqual(try repository.microphoneAudioURL(for: record), urls.microphone)
        XCTAssertEqual(try repository.systemAudioURL(for: record), urls.system)

        try repository.delete(record)

        XCTAssertFalse(FileManager.default.fileExists(atPath: urls.mixed.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: urls.microphone.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: urls.system.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: urls.systemCompressed.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: chunkURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: strayURL.path))
        XCTAssertTrue(repository.load().records.isEmpty)
    }

    func testRepositoryMigratesLegacyIndexAndRefusesToOverwriteCorruption() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-meeting-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let meetingsDirectory = directory.appendingPathComponent("Meetings", isDirectory: true)
        try FileManager.default.createDirectory(at: meetingsDirectory, withIntermediateDirectories: true)
        let record = MeetingRecord(
            title: "旧索引",
            audioFileName: "meeting-\(UUID().uuidString).m4a"
        )
        let legacyData = try JSONEncoder().encode([record])
        try legacyData.write(to: meetingsDirectory.appendingPathComponent("meetings.json"))

        let repository = MeetingRepository(directoryURL: directory)
        let migrated = repository.load()
        XCTAssertEqual(migrated.records.map(\.id), [record.id])
        XCTAssertFalse(migrated.isReadOnly)
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: meetingsDirectory
                    .appendingPathComponent("Records/\(record.id.uuidString).json")
                    .path
            )
        )

        let corruptDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-meeting-corrupt-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: corruptDirectory) }
        let corruptMeetings = corruptDirectory.appendingPathComponent("Meetings", isDirectory: true)
        try FileManager.default.createDirectory(at: corruptMeetings, withIntermediateDirectories: true)
        try Data("{not-json".utf8).write(to: corruptMeetings.appendingPathComponent("meetings.json"))

        let corruptRepository = MeetingRepository(directoryURL: corruptDirectory)
        let corruptLoad = corruptRepository.load()
        XCTAssertTrue(corruptLoad.isReadOnly)
        XCTAssertEqual(corruptLoad.records, [])
        XCTAssertThrowsError(try corruptRepository.save(record)) { error in
            XCTAssertEqual(error as? MeetingRepositoryError, .writesDisabled)
        }
    }

    func testSystemAudioMixDelayUsesLaterCaptureStart() {
        let microphoneStartedAt = Date(timeIntervalSince1970: 100)
        let systemAudioStartedAt = Date(timeIntervalSince1970: 101.25)
        XCTAssertEqual(
            MeetingAudioMixer.systemAudioInsertionDelay(
                microphoneStartedAt: microphoneStartedAt,
                systemAudioStartedAt: systemAudioStartedAt
            ),
            1.25,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            MeetingAudioMixer.systemAudioInsertionDelay(
                microphoneStartedAt: microphoneStartedAt,
                systemAudioStartedAt: nil
            ),
            0
        )
    }

    func testRecordingStyleFormatsHourLongDurations() {
        XCTAssertEqual(MeetingRecordingStyle.formatDuration(59), "00:59")
        XCTAssertEqual(MeetingRecordingStyle.formatDuration(3661), "1:01:01")
        XCTAssertEqual(MeetingRecordingStyle.formatTimestamp(3661), "1:01:01")
    }
}
