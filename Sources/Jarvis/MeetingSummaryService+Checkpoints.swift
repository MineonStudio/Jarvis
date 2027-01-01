import CryptoKit
import Foundation

extension MeetingSummaryService {
    // MARK: - Checkpoints

    func finishedCheckpoint(
        fingerprint: String,
        chunkCount: Int,
        windows: [MeetingSummary],
        finished: MeetingSummary
    ) -> MeetingSummaryCheckpoint {
        var checkpoint = MeetingSummaryCheckpoint(
            transcriptFingerprint: fingerprint,
            stage: .completed,
            completedChunkCount: chunkCount,
            totalChunkCount: chunkCount
        )
        checkpoint.windowSummaries = windows
        checkpoint.finishedSummary = finished
        return checkpoint
    }

    func resumableFinishedSummary(
        _ checkpoint: MeetingSummaryCheckpoint?,
        fingerprint: String
    ) -> MeetingSummary? {
        guard let checkpoint,
              checkpoint.pipelineVersion == MeetingSummaryCheckpoint.currentPipelineVersion,
              checkpoint.transcriptFingerprint == fingerprint,
              checkpoint.stage == .completed,
              let finished = checkpoint.finishedSummary
        else { return nil }
        return finished
    }

    func resumableCheckpoint(
        _ checkpoint: MeetingSummaryCheckpoint?,
        fingerprint: String,
        chunkCount: Int
    ) -> MeetingSummaryCheckpoint? {
        guard let checkpoint,
              checkpoint.pipelineVersion == MeetingSummaryCheckpoint.currentPipelineVersion,
              checkpoint.transcriptFingerprint == fingerprint,
              checkpoint.totalChunkCount == chunkCount,
              let windows = checkpoint.windowSummaries,
              windows.count <= chunkCount
        else { return nil }
        return checkpoint
    }

    func transcriptFingerprint(_ segments: [MeetingTranscriptSegment]) -> String {
        let canonical = segments.map {
            "\($0.id.uuidString)|\($0.startTime)|\($0.endTime)|\($0.speakerID)|\($0.text)"
        }.joined(separator: "\n")
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func publish(_ checkpoint: MeetingSummaryCheckpoint, to handler: CheckpointHandler?) async {
        guard let handler else { return }
        await handler(checkpoint)
    }

    func report(_ progress: Double?, to handler: ProgressHandler?) async {
        guard let handler else { return }
        await handler(progress)
    }

    func send(_ update: MeetingSummaryLiveUpdate, to handler: LiveHandler?) async {
        guard let handler else { return }
        await handler(update)
    }
}
