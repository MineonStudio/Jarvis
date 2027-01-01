import AVFoundation
import Foundation
@testable import Jarvis
import XCTest

extension MeetingTests {
    func testUncertainSpeakerWhenOverlapIsWeakOrSpeechOverlaps() {
        let turns = [
            MeetingMinutesAlgorithm.SpeakerTurn(speakerID: "A", startTime: 0, endTime: 5),
            MeetingMinutesAlgorithm.SpeakerTurn(speakerID: "B", startTime: 5, endTime: 10)
        ]
        XCTAssertEqual(
            MeetingMinutesAlgorithm.assignedSpeakerID(startTime: 0, endTime: 4, turns: turns),
            "A"
        )
        XCTAssertEqual(
            MeetingMinutesAlgorithm.assignedSpeakerID(startTime: 0, endTime: 0.5, turns: turns),
            MeetingMinutesAlgorithm.uncertainSpeakerID
        )
        XCTAssertEqual(
            MeetingMinutesAlgorithm.assignedSpeakerID(startTime: 4, endTime: 6, turns: turns),
            MeetingMinutesAlgorithm.uncertainSpeakerID
        )
        XCTAssertEqual(
            MeetingMinutesAlgorithm.assignedSpeakerID(
                startTime: 0,
                endTime: 2,
                turns: [MeetingMinutesAlgorithm.SpeakerTurn(speakerID: "A", startTime: 0, endTime: 0.4)]
            ),
            MeetingMinutesAlgorithm.uncertainSpeakerID
        )
        XCTAssertEqual(
            MeetingMinutesAlgorithm.assignedSpeakerID(
                startTime: 0,
                endTime: 2,
                turns: [
                    MeetingMinutesAlgorithm.SpeakerTurn(speakerID: "A", startTime: 0, endTime: 0.4),
                    MeetingMinutesAlgorithm.SpeakerTurn(speakerID: "A", startTime: 0.6, endTime: 1.0),
                    MeetingMinutesAlgorithm.SpeakerTurn(speakerID: "A", startTime: 1.2, endTime: 1.6)
                ]
            ),
            "A"
        )
        XCTAssertEqual(
            MeetingMinutesAlgorithm.assignedSpeakerID(
                startTime: 0,
                endTime: 2,
                turns: [
                    MeetingMinutesAlgorithm.SpeakerTurn(speakerID: "A", startTime: 0, endTime: 0.6),
                    MeetingMinutesAlgorithm.SpeakerTurn(speakerID: "A", startTime: 0.2, endTime: 0.8)
                ]
            ),
            MeetingMinutesAlgorithm.uncertainSpeakerID
        )
    }

    func testSystemCaptureStopSilencesTheMeterAndChangesTheFinishedNotice() {
        var level = MeetingSystemLevelState(power: -12)
        level.observe(-8)
        XCTAssertEqual(level.power, -8)
        XCTAssertFalse(MeetingSystemLevelState.shouldFreeze(stopRequested: true))
        XCTAssertTrue(MeetingSystemLevelState.shouldFreeze(stopRequested: false))
        level.freezeSilent()
        level.observe(-3)
        XCTAssertEqual(level.power, MeetingSystemLevelState.silentFloor)
        XCTAssertLessThan(MeetingSystemLevelState.silentFloor, -45)
        XCTAssertNil(
            MeetingSystemAudioStopNotice.message(wroteSystemAudio: false, failureMessage: "系统音频采集中断")
        )
        XCTAssertNil(
            MeetingSystemAudioStopNotice.message(wroteSystemAudio: true, failureMessage: nil)
        )
        XCTAssertEqual(
            MeetingSystemAudioStopNotice.message(
                wroteSystemAudio: true,
                failureMessage: "系统音频采集中断：断开"
            ),
            JarvisFeedbackCopy.systemAudioCaptureInterrupted
        )
        XCTAssertNotEqual(
            JarvisFeedbackCopy.systemAudioCaptureInterrupted,
            JarvisFeedbackCopy.recordingStartedWithoutSystemAudio
        )
    }

    func testFailedTranscriptionDropsOnlyTheTurnsAddedForThatTrack() {
        let turns = [
            MeetingMinutesAlgorithm.SpeakerTurn(speakerID: "system:0", startTime: 0, endTime: 2),
            MeetingMinutesAlgorithm.SpeakerTurn(speakerID: "mic:1", startTime: 0, endTime: 2)
        ]
        let kept = MeetingTrackFailure.turnsAfterFailedTranscription(turns, appendedFrom: 1)
        XCTAssertEqual(kept.map(\.speakerID), ["system:0"])
        let unchanged = MeetingTrackFailure.turnsAfterFailedTranscription(turns, appendedFrom: turns.count)
        XCTAssertEqual(unchanged.map(\.speakerID), ["system:0", "mic:1"])
    }

    func testUtteranceSplitsWhenTheSpeakerChangesAndKeepsThePauseRule() {
        let sameSpeaker = [
            MeetingMinutesAlgorithm.SpeakerTurn(speakerID: "A", startTime: 0, endTime: 4)
        ]
        let handoff = [
            MeetingMinutesAlgorithm.SpeakerTurn(speakerID: "A", startTime: 0, endTime: 1.2),
            MeetingMinutesAlgorithm.SpeakerTurn(speakerID: "B", startTime: 1.5, endTime: 3)
        ]
        XCTAssertFalse(
            MeetingMinutesAlgorithm.shouldSplitUtterance(
                currentText: "我们先看范围",
                current: (0, 1.2),
                next: (1.5, 2.6),
                turns: sameSpeaker
            )
        )
        XCTAssertTrue(
            MeetingMinutesAlgorithm.shouldSplitUtterance(
                currentText: "我们先看范围",
                current: (0, 1.2),
                next: (1.5, 2.6),
                turns: handoff
            )
        )
        XCTAssertTrue(
            MeetingMinutesAlgorithm.shouldSplitUtterance(
                currentText: "我们先看范围",
                current: (0, 1.2),
                next: (3, 4),
                turns: sameSpeaker
            )
        )
        XCTAssertFalse(
            MeetingMinutesAlgorithm.shouldSplitUtterance(
                currentText: "我们先看范围",
                current: (0, 1.2),
                next: (1.5, 2.6),
                turns: []
            )
        )
        XCTAssertTrue(
            MeetingMinutesAlgorithm.shouldSplitUtterance(
                currentText: String(repeating: "字", count: 181),
                current: (0, 1.2),
                next: (1.3, 2),
                turns: sameSpeaker
            )
        )
    }
}

extension MeetingTests {
    func testMeetingSearchMatchesSingleChineseCharacterAndLatinLetter() {
        let record = MeetingRecord(
            title: "产品评审会",
            audioFileName: "meeting-\(UUID().uuidString).m4a",
            transcript: [
                MeetingTranscriptSegment(startTime: 0, endTime: 1, speakerID: "S1", text: "先对齐接口")
            ]
        )

        XCTAssertTrue(record.matchesSearch("评"))
        XCTAssertTrue(record.matchesSearch("会"))
        XCTAssertTrue(record.matchesSearch("接"))
        XCTAssertFalse(record.matchesSearch("A"))
        XCTAssertTrue(MeetingRecord(title: "API 评审", audioFileName: "meeting-\(UUID().uuidString).m4a").matchesSearch("A"))
        XCTAssertTrue(MeetingRecord(title: "Q3 规划", audioFileName: "meeting-\(UUID().uuidString).m4a").matchesSearch("3"))
        XCTAssertFalse(record.matchesSearch("无"))
        XCTAssertTrue(record.matchesSearch(" 评 "))
        XCTAssertTrue(record.matchesSearch(""))
    }

    func testMeetingSearchMatchesSummaryAndActionItems() {
        let record = MeetingRecord(
            title: "产品评审",
            audioFileName: "meeting-\(UUID().uuidString).m4a",
            summary: MeetingSummary(
                overview: "本周交付首版",
                actionItems: [MeetingActionItem(task: "整理接口清单")],
                points: [
                    MeetingDiscussionPoint(id: "P1", title: "离线模式", detail: "断网也能用", evidence: [])
                ]
            )
        )

        XCTAssertTrue(record.matchesSearch("首版"))
        XCTAssertTrue(record.matchesSearch("接口清单"))
        XCTAssertTrue(record.matchesSearch("离线模式"))
        XCTAssertTrue(record.matchesSearch("断网也能用"), "要点的正文也要能搜到")
    }

    func testLegacyMeetingSummaryAndActionItemDecodeNewFieldsWithDefaults() throws {
        let data = Data(
            #"{"overview":"已完成","actionItems":[{"id":"00000000-0000-0000-0000-000000000001","task":"发送纪要","owner":"","dueDate":""}]}"#.utf8
        )

        let summary = try JSONDecoder().decode(MeetingSummary.self, from: data)

        XCTAssertTrue(summary.points.isEmpty)
        XCTAssertEqual(try XCTUnwrap(summary.actionItems.first).ownerLabel, "未指定")
        XCTAssertEqual(try XCTUnwrap(summary.actionItems.first).dueLabel, "未提及")
        XCTAssertFalse(try XCTUnwrap(summary.actionItems.first).isCompleted)
    }

    func testLegacyMeetingRecordDecodesWithoutTheNewAudioFields() throws {
        let id = UUID()
        let json = """
        {"id":"\(id.uuidString)","audioFileName":"meeting-\(id.uuidString).m4a","title":"旧会议"}
        """
        let record = try JSONDecoder().decode(MeetingRecord.self, from: Data(json.utf8))

        XCTAssertEqual(record.title, "旧会议")
        XCTAssertEqual(record.audioChunks, [])
        XCTAssertTrue(record.audioEvents.isEmpty)
        XCTAssertTrue(record.minutesVersions.isEmpty)
        XCTAssertNil(record.captureMode)
        XCTAssertNil(record.awaitingAssets)
        XCTAssertNil(record.diarizationDegraded)
        XCTAssertEqual(record.resolvedCaptureMode, .microphone)
        XCTAssertTrue(record.resolvedCaptureMode.recordsMicrophone)
        XCTAssertEqual(record.status, .failed)
        XCTAssertTrue(record.canRetryProcessing)

        let waiting = """
        {"id":"\(id.uuidString)","audioFileName":"meeting-\(id.uuidString).m4a","title":"占位","status":"failed","awaitingAssets":true}
        """
        let placeholder = try JSONDecoder().decode(MeetingRecord.self, from: Data(waiting.utf8))
        XCTAssertEqual(placeholder.awaitingAssets, true)
        XCTAssertFalse(placeholder.canRetryProcessing)
    }

    func testSystemCaptureModeDoesNotRecordMicrophone() {
        let id = UUID()
        let record = MeetingRecord(
            id: id,
            title: "系统音频会议",
            audioFileName: "meeting-\(id.uuidString).m4a",
            systemAudioFileName: "meeting-\(id.uuidString).system.caf",
            captureMode: .system
        )
        XCTAssertEqual(record.resolvedCaptureMode, .system)
        XCTAssertFalse(record.resolvedCaptureMode.recordsMicrophone)
        XCTAssertEqual(MeetingCaptureMode.system.title, "系统音频")
    }

    func testDiscoveredChunksKeepClosedSlicesAndMarkTheNewestOpen() {
        let id = UUID()
        let first = MeetingAudioChunkFile.microphoneName(meetingID: id, index: 0)
        let second = MeetingAudioChunkFile.microphoneName(meetingID: id, index: 1)
        let names = [first, second, "meeting-\(id.uuidString).mic.m4a", "notes.txt"]
        let discovered = MeetingAudioChunkFile.discoveredChunks(meetingID: id, fileNames: names)

        XCTAssertEqual(discovered.map(\.index), [0, 1])
        XCTAssertTrue(discovered[0].closed)
        XCTAssertFalse(discovered[1].closed)

        let stored = [
            MeetingAudioChunk(
                kind: .microphone,
                index: 1,
                fileName: second,
                startOffset: 30,
                duration: 30,
                closed: true
            )
        ]
        let merged = MeetingAudioChunkFile.mergedChunks(stored: stored, discovered: discovered)
        let latest = merged.first { $0.index == 1 }
        XCTAssertEqual(latest?.closed, true)
        XCTAssertEqual(latest?.duration, 30)
        XCTAssertEqual(latest?.startOffset, 30)
    }

    func testRecoverableChunksDropAnUnplayableOpenSlice() {
        let closed = MeetingAudioChunk(
            kind: .microphone,
            index: 0,
            fileName: "a.m4a",
            startOffset: 0,
            duration: 30,
            closed: true
        )
        let open = MeetingAudioChunk(
            kind: .microphone,
            index: 1,
            fileName: "b.m4a",
            startOffset: 30,
            duration: 4,
            closed: false
        )
        let dropped = MeetingAudioChunkFile.recoverableChunks([closed, open]) { _ in false }
        XCTAssertEqual(dropped, [closed])
        let kept = MeetingAudioChunkFile.recoverableChunks([closed, open]) { $0.index == 1 }
        XCTAssertEqual(kept, [closed, open])
    }

    func testCanonicalAssemblyKeepsAFinishedTrackAndRebuildsTheMissingOne() {
        let bothReady = MeetingCanonicalAssembly.plan(microphoneReady: true, systemReady: true)
        XCTAssertFalse(bothReady.assembleMicrophone)
        XCTAssertFalse(bothReady.assembleSystem)

        let systemMissing = MeetingCanonicalAssembly.plan(microphoneReady: true, systemReady: false)
        XCTAssertFalse(systemMissing.assembleMicrophone)
        XCTAssertTrue(systemMissing.assembleSystem)

        let microphoneMissing = MeetingCanonicalAssembly.plan(microphoneReady: false, systemReady: true)
        XCTAssertTrue(microphoneMissing.assembleMicrophone)
        XCTAssertFalse(microphoneMissing.assembleSystem)
    }

    func testAssemblerConcatenatesClosedSlices() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-meeting-audio-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = directory.appendingPathComponent("a.caf")
        let second = directory.appendingPathComponent("b.caf")
        let output = directory.appendingPathComponent("out.caf")
        try writeSilentCAF(to: first, seconds: 0.2)
        try writeSilentCAF(to: second, seconds: 0.2)

        let duration = try await MeetingAudioAssembler.concatenate(urls: [first, second], outputURL: output)

        XCTAssertGreaterThan(duration, 0.3)
        let playable = await MeetingAudioAssembler.playableDuration(at: output)
        XCTAssertGreaterThan(try XCTUnwrap(playable), 0.3)
    }

    func testMeetingSkillIsAvailableInNavigation() {
        XCTAssertTrue(SkillID.allCases.contains(.meetingNotes))
        XCTAssertEqual(SkillID.meetingNotes.navigationTitle, "会议记录")
    }
}

private func writeSilentCAF(to url: URL, seconds: Double) throws {
    let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    let frames = AVAudioFrameCount(16000 * seconds)
    let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    buffer.frameLength = frames
    try file.write(from: buffer)
}
