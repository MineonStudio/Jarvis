import Foundation

struct MeetingRecord: Codable, Equatable, Identifiable, Sendable {
    static let defaultTitle = "未命名会议"

    let id: UUID
    var title: String
    let createdAt: Date
    var titleIsUserEdited: Bool
    var duration: TimeInterval
    let audioFileName: String
    /// The original microphone track. Older records only have `audioFileName`,
    /// so the repository falls back to that file when this value is nil.
    var microphoneAudioFileName: String?
    /// The original system-audio track captured through ScreenCaptureKit.
    var systemAudioFileName: String?
    /// Seconds to delay the system-audio track when mixing, because ScreenCaptureKit
    /// capture starts after the microphone recorder. Older records treat this as 0.
    var systemAudioStartOffset: TimeInterval?
    var language: MeetingLanguage
    var status: MeetingRecordStatus
    var speakers: [MeetingSpeaker]
    var transcript: [MeetingTranscriptSegment]
    var summary: MeetingSummary?
    var summaryCheckpoint: MeetingSummaryCheckpoint?
    var errorMessage: String?
    /// Set when a recording was still open at the last launch. Processing stays manual.
    var interruptedRecording: Bool?
    /// Nil on records written before capture mode existed. Playback then infers it from the system track.
    var captureMode: MeetingCaptureMode?
    var audioChunks: [MeetingAudioChunk]
    var audioEvents: [MeetingAudioEvent]
    /// True when the row was created before speech assets were installed.
    var awaitingAssets: Bool?
    var diarizationDegraded: Bool?
    var diarizationDegradeReason: String?
    var estimatedSpeakerCount: Int?
    var uncertainSegmentRatio: Double?
    var minutesVersions: [MeetingMinutesVersion]

    init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = Date(),
        duration: TimeInterval = 0,
        audioFileName: String,
        microphoneAudioFileName: String? = nil,
        systemAudioFileName: String? = nil,
        systemAudioStartOffset: TimeInterval? = nil,
        language: MeetingLanguage = .simplifiedChinese,
        status: MeetingRecordStatus = .recording,
        speakers: [MeetingSpeaker] = [],
        transcript: [MeetingTranscriptSegment] = [],
        summary: MeetingSummary? = nil,
        summaryCheckpoint: MeetingSummaryCheckpoint? = nil,
        errorMessage: String? = nil,
        interruptedRecording: Bool? = nil,
        captureMode: MeetingCaptureMode? = nil,
        audioChunks: [MeetingAudioChunk] = [],
        audioEvents: [MeetingAudioEvent] = [],
        awaitingAssets: Bool? = nil,
        diarizationDegraded: Bool? = nil,
        diarizationDegradeReason: String? = nil,
        estimatedSpeakerCount: Int? = nil,
        uncertainSegmentRatio: Double? = nil,
        minutesVersions: [MeetingMinutesVersion] = [],
        titleIsUserEdited: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.titleIsUserEdited = titleIsUserEdited ?? MeetingTitlePolicy.isManuallyNamed(title, createdAt: createdAt)
        self.duration = duration
        self.audioFileName = audioFileName
        self.microphoneAudioFileName = microphoneAudioFileName
        self.systemAudioFileName = systemAudioFileName
        self.systemAudioStartOffset = systemAudioStartOffset
        self.language = language
        self.status = status
        self.speakers = speakers
        self.transcript = transcript
        self.summary = summary
        self.summaryCheckpoint = summaryCheckpoint
        self.errorMessage = errorMessage
        self.interruptedRecording = interruptedRecording
        self.captureMode = captureMode
        self.audioChunks = audioChunks
        self.audioEvents = audioEvents
        self.awaitingAssets = awaitingAssets
        self.diarizationDegraded = diarizationDegraded
        self.diarizationDegradeReason = diarizationDegradeReason
        self.estimatedSpeakerCount = estimatedSpeakerCount
        self.uncertainSegmentRatio = uncertainSegmentRatio
        self.minutesVersions = minutesVersions
    }

    var resolvedCaptureMode: MeetingCaptureMode {
        if let captureMode {
            return captureMode
        }
        return systemAudioFileName == nil ? .microphone : .dual
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case createdAt
        case titleIsUserEdited
        case duration
        case audioFileName
        case microphoneAudioFileName
        case systemAudioFileName
        case systemAudioStartOffset
        case language
        case status
        case speakers
        case transcript
        case summary
        case summaryCheckpoint
        case errorMessage
        case interruptedRecording
        case captureMode
        case audioChunks
        case audioEvents
        case awaitingAssets
        case diarizationDegraded
        case diarizationDegradeReason
        case estimatedSpeakerCount
        case uncertainSegmentRatio
        case minutesVersions
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? Self.defaultTitle
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        titleIsUserEdited = try container.decodeIfPresent(Bool.self, forKey: .titleIsUserEdited)
            ?? MeetingTitlePolicy.isManuallyNamed(title, createdAt: createdAt)
        duration = try container.decodeIfPresent(TimeInterval.self, forKey: .duration) ?? 0
        audioFileName = try container.decode(String.self, forKey: .audioFileName)
        microphoneAudioFileName = try container.decodeIfPresent(String.self, forKey: .microphoneAudioFileName)
        systemAudioFileName = try container.decodeIfPresent(String.self, forKey: .systemAudioFileName)
        systemAudioStartOffset = try container.decodeIfPresent(TimeInterval.self, forKey: .systemAudioStartOffset)
        language = try container.decodeIfPresent(MeetingLanguage.self, forKey: .language) ?? .simplifiedChinese
        status = try container.decodeIfPresent(MeetingRecordStatus.self, forKey: .status) ?? .failed
        speakers = try container.decodeIfPresent([MeetingSpeaker].self, forKey: .speakers) ?? []
        transcript = try container.decodeIfPresent([MeetingTranscriptSegment].self, forKey: .transcript) ?? []
        summary = try container.decodeIfPresent(MeetingSummary.self, forKey: .summary)
        summaryCheckpoint = try container.decodeIfPresent(MeetingSummaryCheckpoint.self, forKey: .summaryCheckpoint)
        errorMessage = try container.decodeIfPresent(String.self, forKey: .errorMessage)
        interruptedRecording = try container.decodeIfPresent(Bool.self, forKey: .interruptedRecording)
        captureMode = try container.decodeIfPresent(MeetingCaptureMode.self, forKey: .captureMode)
        audioChunks = try container.decodeIfPresent([MeetingAudioChunk].self, forKey: .audioChunks) ?? []
        audioEvents = try container.decodeIfPresent([MeetingAudioEvent].self, forKey: .audioEvents) ?? []
        awaitingAssets = try container.decodeIfPresent(Bool.self, forKey: .awaitingAssets)
        diarizationDegraded = try container.decodeIfPresent(Bool.self, forKey: .diarizationDegraded)
        diarizationDegradeReason = try container.decodeIfPresent(String.self, forKey: .diarizationDegradeReason)
        estimatedSpeakerCount = try container.decodeIfPresent(Int.self, forKey: .estimatedSpeakerCount)
        uncertainSegmentRatio = try container.decodeIfPresent(Double.self, forKey: .uncertainSegmentRatio)
        minutesVersions = try container.decodeIfPresent([MeetingMinutesVersion].self, forKey: .minutesVersions) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(titleIsUserEdited, forKey: .titleIsUserEdited)
        try container.encode(duration, forKey: .duration)
        try container.encode(audioFileName, forKey: .audioFileName)
        try container.encodeIfPresent(microphoneAudioFileName, forKey: .microphoneAudioFileName)
        try container.encodeIfPresent(systemAudioFileName, forKey: .systemAudioFileName)
        try container.encodeIfPresent(systemAudioStartOffset, forKey: .systemAudioStartOffset)
        try container.encode(language, forKey: .language)
        try container.encode(status, forKey: .status)
        try container.encode(speakers, forKey: .speakers)
        try container.encode(transcript, forKey: .transcript)
        try container.encodeIfPresent(summary, forKey: .summary)
        try container.encodeIfPresent(summaryCheckpoint, forKey: .summaryCheckpoint)
        try container.encodeIfPresent(errorMessage, forKey: .errorMessage)
        try container.encodeIfPresent(interruptedRecording, forKey: .interruptedRecording)
        try container.encodeIfPresent(captureMode, forKey: .captureMode)
        try container.encode(audioChunks, forKey: .audioChunks)
        try container.encode(audioEvents, forKey: .audioEvents)
        try container.encodeIfPresent(awaitingAssets, forKey: .awaitingAssets)
        try container.encodeIfPresent(diarizationDegraded, forKey: .diarizationDegraded)
        try container.encodeIfPresent(diarizationDegradeReason, forKey: .diarizationDegradeReason)
        try container.encodeIfPresent(estimatedSpeakerCount, forKey: .estimatedSpeakerCount)
        try container.encodeIfPresent(uncertainSegmentRatio, forKey: .uncertainSegmentRatio)
        try container.encode(minutesVersions, forKey: .minutesVersions)
    }

    static func isLegacyGeneratedTitle(_ title: String, createdAt: Date) -> Bool {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return title == "会议 · \(formatter.string(from: createdAt))"
    }

    var resolvedSystemAudioStartOffset: TimeInterval {
        max(0, systemAudioStartOffset ?? 0)
    }

    var canRetryProcessing: Bool {
        if awaitingAssets == true {
            return false
        }
        switch status {
        case .failed, .summaryFailed, .transcribed, .transcribing, .summarizing:
            return true
        case .recording, .ready:
            return false
        }
    }

    func matchesSearch(_ rawQuery: String) -> Bool {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        if title.meetingSearchContains(query) || status.title.meetingSearchContains(query) {
            return true
        }
        if transcript.contains(where: { $0.text.meetingSearchContains(query) }) {
            return true
        }
        guard let summary else { return false }
        let pointText = summary.points.flatMap { [$0.title, $0.detail] }
        return ([summary.overview] + pointText
            + summary.actionItems.map(\.task))
            .contains { $0.meetingSearchContains(query) }
    }

    mutating func applyInterruptedLaunchRecovery() {
        switch status {
        case .recording:
            status = .failed
            interruptedRecording = true
            errorMessage = "录音未正常结束，已保留约 \(MeetingRecordingStyle.formatDuration(duration))。可以手动继续处理，不会自动开始转写。"
        case .transcribing:
            status = .failed
            errorMessage = "转写中断，原始录音已保留，可重新处理"
        case .summarizing:
            if transcript.isEmpty {
                status = .failed
                errorMessage = "总结中断，原始录音已保留，可重新处理"
            } else {
                status = .summaryFailed
                errorMessage = "总结中断，已保留逐字稿，可重新生成纪要"
            }
        case .transcribed, .summaryFailed, .ready, .failed:
            break
        }
    }
}

extension String {
    /// Substring match without locale word-breaking. Chinese locales treat
    /// `localizedCaseInsensitiveContains` as a linguistic search, so a single
    /// character like "会" does not match "会议".
    func meetingSearchContains(_ query: String) -> Bool {
        range(
            of: query,
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        ) != nil
    }
}

struct MeetingRecordDetail: Codable, Equatable, Sendable {
    var speakers: [MeetingSpeaker]
    var transcript: [MeetingTranscriptSegment]
    var summary: MeetingSummary?
    var summaryCheckpoint: MeetingSummaryCheckpoint?
    var minutesVersions: [MeetingMinutesVersion]

    var isEmpty: Bool {
        speakers.isEmpty && transcript.isEmpty && summary == nil && summaryCheckpoint == nil
            && minutesVersions.isEmpty
    }

    private enum CodingKeys: String, CodingKey {
        case speakers
        case transcript
        case summary
        case summaryCheckpoint
        case minutesVersions
    }

    init(
        speakers: [MeetingSpeaker],
        transcript: [MeetingTranscriptSegment],
        summary: MeetingSummary?,
        summaryCheckpoint: MeetingSummaryCheckpoint?,
        minutesVersions: [MeetingMinutesVersion] = []
    ) {
        self.speakers = speakers
        self.transcript = transcript
        self.summary = summary
        self.summaryCheckpoint = summaryCheckpoint
        self.minutesVersions = minutesVersions
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        speakers = try container.decodeIfPresent([MeetingSpeaker].self, forKey: .speakers) ?? []
        transcript = try container.decodeIfPresent([MeetingTranscriptSegment].self, forKey: .transcript) ?? []
        summary = try container.decodeIfPresent(MeetingSummary.self, forKey: .summary)
        summaryCheckpoint = try container.decodeIfPresent(MeetingSummaryCheckpoint.self, forKey: .summaryCheckpoint)
        minutesVersions = try container.decodeIfPresent([MeetingMinutesVersion].self, forKey: .minutesVersions) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(speakers, forKey: .speakers)
        try container.encode(transcript, forKey: .transcript)
        try container.encodeIfPresent(summary, forKey: .summary)
        try container.encodeIfPresent(summaryCheckpoint, forKey: .summaryCheckpoint)
        try container.encode(minutesVersions, forKey: .minutesVersions)
    }
}

extension MeetingRecord {
    var detail: MeetingRecordDetail {
        MeetingRecordDetail(
            speakers: speakers,
            transcript: transcript,
            summary: summary,
            summaryCheckpoint: summaryCheckpoint,
            minutesVersions: minutesVersions
        )
    }

    var metadataCopy: MeetingRecord {
        var copy = self
        copy.speakers = []
        copy.transcript = []
        copy.summary = nil
        copy.summaryCheckpoint = nil
        copy.minutesVersions = []
        return copy
    }

    mutating func applyDetail(_ detail: MeetingRecordDetail) {
        speakers = detail.speakers
        transcript = detail.transcript
        summary = detail.summary
        summaryCheckpoint = detail.summaryCheckpoint
        minutesVersions = detail.minutesVersions
    }

    func markdownDocument(includeTranscript: Bool = true) -> String {
        var lines: [String] = [
            "# \(title)",
            "",
            "- 时间：\(createdAt.formatted(date: .long, time: .shortened))",
            "- 时长：\(MeetingRecordingStyle.formatDuration(duration))",
            "- 状态：\(status.title)"
        ]
        if !speakers.isEmpty {
            lines.append("- 说话人：\(speakers.map(\.name).joined(separator: "、"))")
        }
        if let summary {
            lines.append("")
            lines.append("## 概要")
            if !summary.overview.isEmpty {
                lines.append("")
                lines.append(summary.overview)
            }
            let points = summary.points
            if !points.isEmpty {
                lines.append("")
                lines.append("## 讨论要点")
                for point in points {
                    lines.append("")
                    lines.append("- **\(point.title)**")
                    if !point.detail.isEmpty {
                        lines.append("  \(point.detail)")
                    }
                    appendEvidence(point.evidence, to: &lines)
                }
            }
            if !summary.actionItems.isEmpty {
                lines.append("")
                lines.append("## 待办")
                for item in summary.actionItems {
                    lines.append("")
                    lines.append("- [\(item.isCompleted ? "x" : " ")] \(item.task)")
                    lines.append("  负责人：\(item.ownerLabel)")
                    lines.append("  期限：\(item.dueDisplayLabel(meetingDate: createdAt))")
                    appendEvidence(item.evidence, to: &lines)
                }
            }
        }
        if includeTranscript, !transcript.isEmpty {
            lines.append("")
            lines.append("## 逐字稿")
            lines.append("")
            for segment in transcript {
                let speaker = speakers.first { $0.id == segment.speakerID }?.name ?? segment.speakerID
                lines.append("**\(speaker)** \(MeetingRecordingStyle.formatTimestamp(segment.startTime))")
                lines.append("")
                lines.append(segment.text)
                lines.append("")
            }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    func plainTranscriptDocument() -> String {
        var lines = [
            title,
            createdAt.formatted(date: .long, time: .shortened),
            ""
        ]
        if !speakers.isEmpty {
            lines.append(speakers.map { "\($0.name)（\($0.id)）" }.joined(separator: "\n"))
            lines.append("")
        }
        for segment in transcript {
            let speaker = speakers.first { $0.id == segment.speakerID }?.name ?? segment.speakerID
            lines.append("[\(MeetingRecordingStyle.formatTimestamp(segment.startTime))] \(speaker)：\(segment.text)")
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    private func appendEvidence(_ evidence: [MeetingEvidence], to lines: inout [String]) {
        for item in evidence {
            let stamp = MeetingRecordingStyle.formatTimestamp(TimeInterval(item.startMs) / 1000)
            lines.append("  - 出处 [\(stamp)] \(item.quote)")
        }
    }
}

enum MeetingTranscriptConsent {
    private static let key = "jarvis.meeting.transcriptOutboundConfirmed"

    static var isConfirmed: Bool {
        UserDefaults.standard.bool(forKey: key)
    }

    static func confirm() {
        UserDefaults.standard.set(true, forKey: key)
    }
}

struct MeetingTranscriptionTrack: Sendable {
    var url: URL
    var timeOffset: TimeInterval
    var trackID: String
}

struct MeetingTranscriptionResult: Sendable {
    var speakers: [MeetingSpeaker]
    var segments: [MeetingTranscriptSegment]
    var diarizationDegraded: Bool
    var diarizationDegradeReason: String?
    var estimatedSpeakerCount: Int
    var uncertainSegmentRatio: Double

    init(
        speakers: [MeetingSpeaker],
        segments: [MeetingTranscriptSegment],
        diarizationDegraded: Bool = false,
        diarizationDegradeReason: String? = nil,
        estimatedSpeakerCount: Int = 0,
        uncertainSegmentRatio: Double = 0
    ) {
        self.speakers = speakers
        self.segments = segments
        self.diarizationDegraded = diarizationDegraded
        self.diarizationDegradeReason = diarizationDegradeReason
        self.estimatedSpeakerCount = estimatedSpeakerCount
        self.uncertainSegmentRatio = uncertainSegmentRatio
    }
}
