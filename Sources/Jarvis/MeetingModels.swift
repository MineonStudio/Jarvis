import Foundation

enum MeetingLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case simplifiedChinese = "zh-CN"
    case english = "en-US"

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .simplifiedChinese: "中文"
        case .english: "English"
        }
    }
}

enum MeetingRecordStatus: String, Codable, Sendable {
    case recording
    case transcribing
    case transcribed
    case summarizing
    case summaryFailed
    case ready
    case failed

    var title: String {
        switch self {
        case .recording: "正在录音"
        case .transcribing: "正在转写"
        case .transcribed: "转写已完成"
        case .summarizing: "正在生成总结"
        case .summaryFailed: "纪要生成失败"
        case .ready: "纪要已完成"
        case .failed: "处理失败"
        }
    }
}

enum MeetingProcessingStage: String, Sendable {
    case transcribing
    case diarizing
    case summarizing
    /// The model is thinking out loud before it writes any minutes.
    case thinking

    var title: String {
        switch self {
        case .transcribing: "正在转写录音"
        case .diarizing: "正在识别说话人"
        case .summarizing: "正在生成会议总结"
        case .thinking: "模型正在思考"
        }
    }
}

enum MeetingSummaryStage: String, Codable, Sendable {
    case extractingFacts
    case synthesizing
    case completed
    case failed
}

struct MeetingSummaryCheckpoint: Codable, Equatable, Sendable {
    /// 3: the pipeline streams one request, validates items as they arrive, and asks the
    /// model for segment keywords instead of copied sentences. Earlier checkpoints were
    /// produced by a different prompt and are not resumed.
    static let currentPipelineVersion = 3

    var pipelineVersion: Int
    var transcriptFingerprint: String
    var stage: MeetingSummaryStage
    var completedChunkCount: Int
    var totalChunkCount: Int
    var updatedAt: Date
    /// Window minutes already accepted. A resumed run does not repeat those windows.
    var windowSummaries: [MeetingSummary]?
    /// Present only after a run finished. Resuming that checkpoint does not call the API again.
    var finishedSummary: MeetingSummary?

    init(
        transcriptFingerprint: String,
        stage: MeetingSummaryStage,
        completedChunkCount: Int,
        totalChunkCount: Int,
        updatedAt: Date = Date()
    ) {
        pipelineVersion = Self.currentPipelineVersion
        self.transcriptFingerprint = transcriptFingerprint
        self.stage = stage
        self.completedChunkCount = completedChunkCount
        self.totalChunkCount = totalChunkCount
        self.updatedAt = updatedAt
        windowSummaries = nil
        finishedSummary = nil
    }
}

enum MeetingModelPreparationStage: String, CaseIterable, Identifiable, Sendable {
    case paraformer
    var id: Self {
        self
    }
}

struct MeetingModelAvailability: Equatable, Sendable {
    let paraformerReady: Bool
    var isReady: Bool {
        paraformerReady
    }
}

enum MeetingModelOperation: Equatable, Sendable {
    case download
    case remove
}

enum MeetingModelPreparationState: Equatable, Sendable {
    case checking
    case notReady(MeetingModelAvailability)
    case downloading(stage: MeetingModelPreparationStage, progress: Double)
    case removing(MeetingModelPreparationStage)
    case ready
    case failed(stage: MeetingModelPreparationStage?, operation: MeetingModelOperation, message: String)

    var isReady: Bool {
        if case .ready = self {
            return true
        }
        return false
    }
}

enum MeetingProcessingState: Equatable, Sendable {
    case idle
    case recording
    case processing(stage: MeetingProcessingStage, progress: Double?)
    case awaitingConfiguration
    case ready
    case failed(String)

    var title: String {
        switch self {
        case .idle: "准备录音"
        case .recording: "正在录音"
        case let .processing(stage, _): stage.title
        case .awaitingConfiguration: "转写已完成，待生成总结"
        case .ready: "纪要已完成"
        case .failed: "处理失败"
        }
    }
}

struct MeetingSpeaker: Codable, Equatable, Identifiable, Sendable {
    let id: String
    var name: String
    let colorIndex: Int
}

struct MeetingTranscriptSegment: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let startTime: TimeInterval
    let endTime: TimeInterval
    var speakerID: String
    let text: String
    var confidence: Double?
    var isUncertainSpeaker: Bool

    init(
        id: UUID = UUID(),
        startTime: TimeInterval,
        endTime: TimeInterval,
        speakerID: String,
        text: String,
        confidence: Double? = nil,
        isUncertainSpeaker: Bool = false
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.speakerID = speakerID
        self.text = text
        self.confidence = confidence
        self.isUncertainSpeaker = isUncertainSpeaker
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case startTime
        case endTime
        case speakerID
        case text
        case confidence
        case isUncertainSpeaker
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        startTime = try container.decode(TimeInterval.self, forKey: .startTime)
        endTime = try container.decode(TimeInterval.self, forKey: .endTime)
        speakerID = try container.decode(String.self, forKey: .speakerID)
        text = try container.decode(String.self, forKey: .text)
        confidence = try container.decodeIfPresent(Double.self, forKey: .confidence)
        isUncertainSpeaker = try container.decodeIfPresent(Bool.self, forKey: .isUncertainSpeaker) ?? false
    }
}

struct MeetingEvidence: Codable, Equatable, Sendable, Identifiable {
    var segmentID: UUID
    var startMs: Int
    var endMs: Int
    var quote: String

    var id: String {
        "\(segmentID.uuidString)|\(startMs)|\(quote)"
    }
}

struct MeetingDiscussionPoint: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var detail: String
    var evidence: [MeetingEvidence]
    var isUserEdited: Bool

    init(
        id: String,
        title: String,
        detail: String,
        evidence: [MeetingEvidence],
        isUserEdited: Bool = false
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.evidence = evidence
        self.isUserEdited = isUserEdited
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case detail
        case evidence
        case isUserEdited
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        detail = try container.decodeIfPresent(String.self, forKey: .detail) ?? ""
        evidence = try container.decodeIfPresent([MeetingEvidence].self, forKey: .evidence) ?? []
        isUserEdited = try container.decodeIfPresent(Bool.self, forKey: .isUserEdited) ?? false
    }
}

struct MeetingActionItem: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var task: String
    var owner: String
    var dueDate: String
    var isCompleted: Bool
    var evidence: [MeetingEvidence]
    var ownerMissing: String?
    var dueMissing: String?
    var isUserEdited: Bool

    init(
        id: UUID = UUID(),
        task: String,
        owner: String = "",
        dueDate: String = "",
        isCompleted: Bool = false,
        evidence: [MeetingEvidence] = [],
        ownerMissing: String? = nil,
        dueMissing: String? = nil,
        isUserEdited: Bool = false
    ) {
        self.id = id
        self.task = task
        self.owner = owner
        self.dueDate = dueDate
        self.isCompleted = isCompleted
        self.evidence = evidence
        self.ownerMissing = ownerMissing
        self.dueMissing = dueMissing
        self.isUserEdited = isUserEdited
    }

    var ownerLabel: String {
        let name = owner.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty {
            return name
        }
        return ownerMissing ?? MeetingMinutesAlgorithm.ownerMissingLabel
    }

    var dueLabel: String {
        let due = dueDate.trimmingCharacters(in: .whitespacesAndNewlines)
        if !due.isEmpty {
            return due
        }
        return dueMissing ?? MeetingMinutesAlgorithm.dueMissingLabel
    }

    func dueDisplayLabel(meetingDate: Date) -> String {
        MeetingDueDate.label(dueLabel, meetingDate: meetingDate)
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case task
        case owner
        case dueDate
        case isCompleted
        case evidence
        case ownerMissing
        case dueMissing
        case isUserEdited
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        task = try container.decode(String.self, forKey: .task)
        owner = try container.decodeIfPresent(String.self, forKey: .owner) ?? ""
        dueDate = try container.decodeIfPresent(String.self, forKey: .dueDate) ?? ""
        isCompleted = try container.decodeIfPresent(Bool.self, forKey: .isCompleted) ?? false
        evidence = try container.decodeIfPresent([MeetingEvidence].self, forKey: .evidence) ?? []
        ownerMissing = try container.decodeIfPresent(String.self, forKey: .ownerMissing)
        dueMissing = try container.decodeIfPresent(String.self, forKey: .dueMissing)
        isUserEdited = try container.decodeIfPresent(Bool.self, forKey: .isUserEdited) ?? false
    }
}

struct MeetingSummary: Codable, Equatable, Sendable {
    var overview: String
    var actionItems: [MeetingActionItem]
    var points: [MeetingDiscussionPoint]
    var overviewIsUserEdited: Bool

    init(
        overview: String,
        actionItems: [MeetingActionItem],
        points: [MeetingDiscussionPoint] = [],
        overviewIsUserEdited: Bool = false
    ) {
        self.overview = overview
        self.actionItems = actionItems
        self.points = points
        self.overviewIsUserEdited = overviewIsUserEdited
    }

    private enum CodingKeys: String, CodingKey {
        case overview
        case actionItems
        case points
        case overviewIsUserEdited
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        overview = try container.decodeIfPresent(String.self, forKey: .overview) ?? ""
        actionItems = try container.decodeIfPresent([MeetingActionItem].self, forKey: .actionItems) ?? []
        points = try container.decodeIfPresent([MeetingDiscussionPoint].self, forKey: .points) ?? []
        overviewIsUserEdited = try container.decodeIfPresent(Bool.self, forKey: .overviewIsUserEdited) ?? false
    }
}
