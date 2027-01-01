import AppKit
import AVFoundation
import Foundation
import UniformTypeIdentifiers

extension AppModel {
    func summarizeMeeting(recordID: UUID, preserveUserEdits: Bool = true) {
        guard meetingRecords.contains(where: { $0.id == recordID }) else { return }
        ensureMeetingDetailLoaded(recordID)
        guard AIAPIConfiguration.load().isConfigured else {
            openSettings()
            showToast(JarvisFeedbackCopy.configureAIFirst, destination: .main)
            return
        }
        guard MeetingTranscriptConsent.isConfirmed else {
            meetingPreserveUserEdits = preserveUserEdits
            meetingTranscriptConsentRecordID = recordID
            return
        }
        if !preserveUserEdits, let index = meetingRecords.firstIndex(where: { $0.id == recordID }),
           let summary = meetingRecords[index].summary
        {
            meetingRecords[index].minutesVersions.append(MeetingMinutesVersion(summary: summary))
            meetingRecords[index].summaryCheckpoint = nil
            persistMeeting(meetingRecords[index])
        }
        meetingPreserveUserEdits = preserveUserEdits
        enqueueMeetingProcessing(
            recordID: recordID,
            kind: .summarizeOnly,
            preserveUserEdits: preserveUserEdits
        )
    }

    func confirmMeetingTranscriptConsent() {
        MeetingTranscriptConsent.confirm()
        let recordID = meetingTranscriptConsentRecordID
        meetingTranscriptConsentRecordID = nil
        if let recordID {
            summarizeMeeting(recordID: recordID, preserveUserEdits: meetingPreserveUserEdits)
        }
    }

    func cancelMeetingTranscriptConsent() {
        meetingTranscriptConsentRecordID = nil
    }

    func retryMeetingProcessing(_ record: MeetingRecord) {
        ensureMeetingDetailLoaded(record.id)
        let current = meetingRecords.first { $0.id == record.id } ?? record
        if current.transcript.isEmpty {
            enqueueMeetingProcessing(recordID: current.id, kind: .transcribeAndSummarize)
        } else {
            enqueueMeetingProcessing(recordID: current.id, kind: .summarizeOnly)
        }
    }

    /// Stops the run in flight — including the request itself, which is cancelled mid-stream.
    /// Everything already produced stays: the transcript, the finished windows, and whatever
    /// part of the minutes had arrived.
    func cancelMeetingProcessing() {
        guard meetingProcessingTask != nil else { return }
        meetingProcessingTask?.cancel()
        meetingProcessingTask = nil
        let activeID = meetingActiveProcessingID
        meetingActiveProcessingID = nil
        if let activeID {
            meetingLiveSummaries[activeID] = nil
        }
        if let activeID, let index = meetingRecords.firstIndex(where: { $0.id == activeID }) {
            meetingRecords[index].status = meetingRecords[index].transcript.isEmpty ? .failed : .summaryFailed
            meetingRecords[index].errorMessage = JarvisFeedbackCopy.processingStopped
            persistMeeting(meetingRecords[index])
        }
        meetingProcessingState = .idle
        showToast(JarvisFeedbackCopy.processingStopped)
        startNextMeetingProcessingIfNeeded()
    }

    func ensureMeetingDetailLoaded(_ id: UUID) {
        guard let index = meetingRecords.firstIndex(where: { $0.id == id }) else { return }
        if !meetingRecords[index].detail.isEmpty {
            return
        }
        guard let detail = meetingRepository.loadDetail(for: id), !detail.isEmpty else { return }
        meetingRecords[index].applyDetail(detail)
    }

    func matchingMeetingIDs(searchText: String) async -> Set<UUID> {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return Set(meetingRecords.map(\.id)) }
        let records = meetingRecords
        let repository = meetingRepository
        return await Task.detached(priority: .userInitiated) {
            Set(records.compactMap { record in
                record.matchesSearch(query)
                    || repository.detailMatchesSearch(for: record.id, query: query)
                    ? record.id
                    : nil
            })
        }.value
    }

    func enqueueMeetingProcessing(
        recordID: UUID,
        kind: MeetingProcessingJob.Kind,
        preserveUserEdits: Bool = true
    ) {
        if meetingActiveProcessingID == recordID {
            return
        }
        let job = MeetingProcessingJob(
            recordID: recordID,
            kind: kind,
            preserveUserEdits: preserveUserEdits
        )
        if !meetingProcessingQueue.contains(job) {
            meetingProcessingQueue.append(job)
        }
        startNextMeetingProcessingIfNeeded()
    }

    func startNextMeetingProcessingIfNeeded() {
        while meetingActiveProcessingID == nil, !meetingProcessingQueue.isEmpty {
            let job = meetingProcessingQueue.removeFirst()
            guard let record = meetingRecords.first(where: { $0.id == job.recordID }) else { continue }
            switch job.kind {
            case .transcribeAndSummarize:
                processMeeting(record)
            case .summarizeOnly:
                startSummarizeTask(record, preserveUserEdits: job.preserveUserEdits)
            }
        }
    }

    private func processMeeting(_ record: MeetingRecord) {
        meetingActiveProcessingID = record.id
        if let index = meetingRecords.firstIndex(where: { $0.id == record.id }) {
            meetingRecords[index].status = .transcribing
            meetingRecords[index].interruptedRecording = false
            persistMeeting(meetingRecords[index])
        }
        meetingProcessingState = .processing(stage: .diarizing, progress: 0)
        lastMeetingProgressStage = .diarizing
        lastMeetingProgressValue = 0
        meetingProcessingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { completeActiveMeetingProcessing(for: record.id) }
            do {
                let transcription: MeetingTranscriptionResult
                let captureDirectory = meetingRepository.captureDirectory(for: record.id)
                if let completed = meetingCompletedTranscriptions.removeValue(forKey: record.id) {
                    transcription = completed
                } else if FileManager.default.fileExists(atPath: captureDirectory.path) {
                    transcription = try await MeetingLiveEngine.recover(
                        directory: captureDirectory,
                        audioURL: meetingRepository.recordingURLs(for: record.id).mixed
                    )
                    markMeetingAudioRewritten(record.id)
                } else {
                    // Existing meetings remain readable and can be reprocessed with the new engine.
                    let prepared = try await prepareAudioForTranscription(record)
                    let sourceRecord = meetingRecords.first { $0.id == record.id } ?? record
                    transcription = try await meetingTranscriptionService.transcribeTracks(
                        transcriptionTracks(
                            for: sourceRecord,
                            mixedURL: prepared.mixedURL,
                            systemAudioFileName: prepared.systemAudioFileName
                        ), language: record.language
                    ) { [weak self] stage, progress in
                        Task { @MainActor [weak self] in
                            guard let self, self.meetingActiveProcessingID == record.id else { return }
                            self.meetingProcessingState = .processing(stage: stage, progress: progress)
                        }
                    }
                }
                try Task.checkCancellation()

                guard let currentIndex = meetingRecords.firstIndex(where: { $0.id == record.id }) else { return }
                let updatedRecord = try MeetingTranscriptCommit.applying(transcription, to: meetingRecords[currentIndex])
                meetingRecords[currentIndex] = updatedRecord
                try meetingRepository.save(updatedRecord)
                noteMeetingTranscriptReady(updatedRecord)
                try? FileManager.default.removeItem(at: captureDirectory)

                let configuration = AIAPIConfiguration.load()
                guard configuration.isConfigured else {
                    meetingProcessingState = .awaitingConfiguration
                    showToast(JarvisFeedbackCopy.configureAIFirst)
                    return
                }
                guard MeetingTranscriptConsent.isConfirmed else {
                    meetingTranscriptConsentRecordID = updatedRecord.id
                    meetingProcessingState = .idle
                    return
                }
                try await performSummarize(
                    updatedRecord,
                    configuration: configuration,
                    preserveUserEdits: true
                )
            } catch is CancellationError {
                return
            } catch {
                updateMeetingFailure(recordID: record.id, message: error.localizedDescription)
            }
        }
    }

    private func startSummarizeTask(_ record: MeetingRecord, preserveUserEdits: Bool = true) {
        ensureMeetingDetailLoaded(record.id)
        let record = meetingRecords.first { $0.id == record.id } ?? record
        let configuration = AIAPIConfiguration.load()
        guard !record.transcript.isEmpty else {
            meetingProcessingState = .failed("逐字稿为空，暂时无法生成总结")
            return
        }
        guard configuration.isConfigured else {
            meetingProcessingState = .awaitingConfiguration
            showToast(JarvisFeedbackCopy.configureAIFirst)
            return
        }
        guard MeetingTranscriptConsent.isConfirmed else {
            meetingTranscriptConsentRecordID = record.id
            meetingProcessingState = .idle
            return
        }

        meetingActiveProcessingID = record.id
        if let index = meetingRecords.firstIndex(where: { $0.id == record.id }) {
            meetingRecords[index].status = .summarizing
            persistMeeting(meetingRecords[index])
        }
        meetingProcessingState = .processing(stage: .summarizing, progress: nil)
        meetingProcessingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { completeActiveMeetingProcessing(for: record.id) }
            do {
                try await performSummarize(
                    record,
                    configuration: configuration,
                    preserveUserEdits: preserveUserEdits
                )
            } catch is CancellationError {
                return
            } catch {
                updateMeetingFailure(recordID: record.id, message: error.localizedDescription)
            }
        }
    }

    /// What the meeting view shows right now: the answer still arriving, or the minutes
    /// that are actually stored.
    func displayedMeetingSummary(for record: MeetingRecord) -> MeetingSummary? {
        meetingLiveSummaries[record.id] ?? record.summary
    }

    private func performSummarize(
        _ record: MeetingRecord,
        configuration: AIAPIConfiguration,
        preserveUserEdits: Bool
    ) async throws {
        cancelMeetingTitleGeneration(record.id)
        if let index = meetingRecords.firstIndex(where: { $0.id == record.id }) {
            meetingRecords[index].status = .summarizing
            persistMeeting(meetingRecords[index])
        }
        meetingProcessingState = .processing(stage: .summarizing, progress: nil)
        let operationID = JarvisLog.operationID()
        JarvisLog.notice(
            category: .meeting,
            event: "summary.begin",
            operationID: operationID,
            fields: [
                "meetingID": record.id.uuidString,
                "transcriptSegments": String(record.transcript.count),
                "resuming": record.summaryCheckpoint == nil ? "false" : "true"
            ]
        )
        let summary = try await MeetingSummaryService(
            api: aiTextCompletionAPI,
            policy: AIStreamingPolicy.load(configuration: configuration)
        ).summarize(
            record: record,
            configuration: configuration,
            checkpoint: preserveUserEdits ? record.summaryCheckpoint : nil,
            preserveUserEdits: preserveUserEdits,
            onCheckpoint: { [weak self] checkpoint in
                guard let self,
                      let index = self.meetingRecords.firstIndex(where: { $0.id == record.id })
                else { return }
                self.meetingRecords[index].summaryCheckpoint = checkpoint
                self.persistMeeting(self.meetingRecords[index])
                JarvisLog.info(
                    category: .meeting,
                    event: "summary.checkpoint",
                    operationID: operationID,
                    fields: [
                        "meetingID": record.id.uuidString,
                        "stage": checkpoint.stage.rawValue,
                        "completedChunks": String(checkpoint.completedChunkCount),
                        "totalChunks": String(checkpoint.totalChunkCount)
                    ]
                )
            },
            onProgress: { [weak self] progress in
                guard let self, self.meetingActiveProcessingID == record.id else { return }
                self.meetingProcessingState = .processing(stage: .summarizing, progress: progress)
            },
            onLiveUpdate: { [weak self] update in
                guard let self, self.meetingActiveProcessingID == record.id else { return }
                switch update {
                case .thinking:
                    self.meetingProcessingState = .processing(stage: .thinking, progress: nil)
                case let .draft(draft):
                    self.meetingProcessingState = .processing(stage: .summarizing, progress: nil)
                    // Shown while the model is still writing. It lives beside the records,
                    // not in them, so nothing partial is stored or exported.
                    self.meetingLiveSummaries[record.id] = draft
                }
            }
        )
        meetingLiveSummaries[record.id] = nil
        guard let index = meetingRecords.firstIndex(where: { $0.id == record.id }) else { return }
        meetingRecords[index].summary = summary
        meetingRecords[index].status = .ready
        meetingRecords[index].summaryCheckpoint = nil
        meetingRecords[index].errorMessage = nil
        persistMeeting(meetingRecords[index])
        JarvisLog.notice(
            category: .meeting,
            event: "summary.complete",
            operationID: operationID,
            result: "success",
            fields: [
                "meetingID": record.id.uuidString,
                "actionItems": String(summary.actionItems.count)
            ]
        )
        meetingProcessingState = .ready
        noteMeetingSummaryReady(record)
        generateMeetingTitle(recordID: record.id, summary: summary, configuration: configuration)
    }

    private func completeActiveMeetingProcessing(for recordID: UUID) {
        meetingLiveSummaries[recordID] = nil
        guard meetingActiveProcessingID == recordID else { return }
        meetingActiveProcessingID = nil
        meetingProcessingTask = nil
        startNextMeetingProcessingIfNeeded()
    }

    func finishStoppedMeeting(
        recordID: UUID,
        result: MeetingRecordingStopResult,
        processAfterStop: Bool,
        failureMessage: String? = nil
    ) {
        guard let index = meetingRecords.firstIndex(where: { $0.id == recordID }) else { return }
        var record = meetingRecords[index]
        record.duration = result.duration
        record.systemAudioStartOffset = 0
        if result.systemAudioStarted,
           let systemAudioURL = try? meetingRepository.systemAudioURL(for: record),
           !isReadyAudioFile(at: systemAudioURL)
        {
            record.systemAudioFileName = nil
        }
        if let failureMessage {
            record.status = .failed
            record.errorMessage = failureMessage
            meetingRecords[index] = record
            persistMeeting(record)
            meetingProcessingState = .failed(failureMessage)
            return
        }
        meetingRecords[index] = record
        persistMeeting(record)
        if let message = MeetingSystemAudioStopNotice.message(
            wroteSystemAudio: result.systemAudioStarted,
            failureMessage: result.systemAudioErrorMessage
        ) {
            showToast(message)
        }
        if processAfterStop {
            enqueueMeetingProcessing(recordID: record.id, kind: .transcribeAndSummarize)
        }
    }

    private func updateMeetingFailure(recordID: UUID, message: String) {
        var hasTranscript = false
        if let index = meetingRecords.firstIndex(where: { $0.id == recordID }) {
            hasTranscript = !meetingRecords[index].transcript.isEmpty
            meetingRecords[index].status = hasTranscript ? .summaryFailed : .failed
            meetingRecords[index].errorMessage = message
            if var checkpoint = meetingRecords[index].summaryCheckpoint {
                checkpoint.stage = .failed
                checkpoint.updatedAt = Date()
                meetingRecords[index].summaryCheckpoint = checkpoint
            }
            persistMeeting(meetingRecords[index])
            let failureEvent = hasTranscript ? "summary.failed" : "processing.failed"
            JarvisLog.error(
                category: .meeting,
                event: failureEvent,
                fields: [
                    "meetingID": recordID.uuidString,
                    "hasTranscript": hasTranscript ? "true" : "false"
                ]
            )
        }
        meetingProcessingState = .failed(message)
        let failureCopy = hasTranscript ? JarvisFeedbackCopy.summaryFailed : JarvisFeedbackCopy.processingFailed
        showToast(failureCopy)
        noteMeetingProcessingFailure(recordID: recordID, hasTranscript: hasTranscript)
    }

    func reusableMeetingPlaceholder(recordID: UUID?) -> MeetingRecord? {
        let candidate = recordID ?? selectedMeetingID
        guard let candidate,
              let record = meetingRecords.first(where: { $0.id == candidate }),
              record.awaitingAssets == true
        else { return nil }
        return record
    }

    func sampleMeetingLevel() {
        let level = meetingRecordingPaused
            ? 0
            : MeetingAudioLevel.normalized(meetingRecorder.systemAveragePower())
        meetingLevelHistory.append(level)
        let limit = Self.meetingLevelHistoryLimit
        if meetingLevelHistory.count > limit {
            meetingLevelHistory.removeFirst(meetingLevelHistory.count - limit)
        }
    }

    private static let meetingLevelHistoryLimit = 48

    func warnIfMeetingDiskIsLow(recordingID: UUID) {
        let directory = meetingRepository.recordingsDirectoryURL
        let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let bytes = values?.volumeAvailableCapacityForImportantUsage, bytes < 512 * 1024 * 1024 {
            noteMeetingDiskLow(recordingID)
        }
    }

    func snapshotRecordingIfNeeded(_ id: UUID) {
        let bucket = Int(meetingElapsed / 30)
        guard bucket > 0, bucket != meetingRecoverySnapshotBucket else { return }
        meetingRecoverySnapshotBucket = bucket
        guard let index = meetingRecords.firstIndex(where: { $0.id == id }) else { return }
        meetingRecords[index].duration = meetingElapsed
        persistMeeting(meetingRecords[index])
    }

    @discardableResult
    func persistMeeting(_ record: MeetingRecord) -> Bool {
        do {
            try meetingRepository.save(record)
            return true
        } catch {
            JarvisLog.error(
                category: .storage,
                event: "meeting.persist.failed",
                error: error,
                fields: ["meetingID": record.id.uuidString]
            )
            showToast(JarvisFeedbackCopy.saveFailed)
            return false
        }
    }

    private func isReadyAudioFile(at url: URL) -> Bool {
        MeetingAudioMixer.isReadyAudioFile(at: url)
    }

    func updateMeetingMenuBarState() {
        JarvisMenuBarController.shared.updateMeetingRecordingState(
            isRecording: meetingCurrentRecordingID != nil,
            elapsed: meetingElapsed,
            modelsReady: meetingModelsReady
        )
    }
}

struct MeetingProcessingJob: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case transcribeAndSummarize
        case summarizeOnly
    }

    let recordID: UUID
    let kind: Kind
    var preserveUserEdits: Bool = true
}
