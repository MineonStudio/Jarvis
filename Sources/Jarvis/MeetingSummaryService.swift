import Foundation

/// What the meeting view shows while the answer is still being written.
enum MeetingSummaryLiveUpdate: Equatable, Sendable {
    /// The model has started answering: thinking tokens are arriving, no minutes yet.
    case thinking
    case draft(MeetingSummary)
}

struct MeetingSummaryService: Sendable {
    typealias CheckpointHandler = @MainActor @Sendable (MeetingSummaryCheckpoint) -> Void
    typealias ProgressHandler = @MainActor @Sendable (Double?) -> Void
    typealias LiveHandler = @MainActor @Sendable (MeetingSummaryLiveUpdate) -> Void

    let api: any AITextCompletionAPI
    var policy: AIStreamingPolicy = .default
    var budgets: AIContextBudgetStore = .shared

    private static let maxConcurrentSummaryRequests = 3

    func summarize(
        record: MeetingRecord,
        configuration: AIAPIConfiguration,
        checkpoint: MeetingSummaryCheckpoint? = nil,
        preserveUserEdits: Bool = true,
        onCheckpoint: CheckpointHandler? = nil,
        onProgress: ProgressHandler? = nil,
        onLiveUpdate: LiveHandler? = nil
    ) async throws -> MeetingSummary {
        do {
            return try await summarizeUnchecked(
                record: record,
                configuration: configuration,
                checkpoint: checkpoint,
                preserveUserEdits: preserveUserEdits,
                callbacks: Callbacks(checkpoint: onCheckpoint, progress: onProgress, live: onLiveUpdate)
            )
        } catch {
            throw MeetingMinutesError.classify(error)
        }
    }

    private struct Callbacks: Sendable {
        let checkpoint: CheckpointHandler?
        let progress: ProgressHandler?
        let live: LiveHandler?
    }

    private func summarizeUnchecked(
        record: MeetingRecord,
        configuration: AIAPIConfiguration,
        checkpoint: MeetingSummaryCheckpoint?,
        preserveUserEdits: Bool,
        callbacks: Callbacks
    ) async throws -> MeetingSummary {
        guard !record.transcript.isEmpty else {
            throw AIAPIError.emptyGeneratedContent(context: "会议逐字稿")
        }
        let fingerprint = transcriptFingerprint(record.transcript)
        if let finished = resumableFinishedSummary(checkpoint, fingerprint: fingerprint) {
            return preserveUserEdits
                ? MeetingMinutesAlgorithm.merging(finished, preserving: record.summary)
                : finished
        }

        let context = SummaryContext(
            record: record,
            configuration: configuration,
            index: TranscriptIndex(transcript: record.transcript),
            fingerprint: fingerprint,
            speakerNames: record.speakers.map(\.name)
        )
        let lines = MeetingTranscriptFormat.render(
            segments: record.transcript,
            speakerNames: Dictionary(record.speakers.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }),
            shortIDs: context.index.shortIDs
        ).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        // One request covers a normal meeting. Splitting is for models that cannot take
        // the whole transcript, not the default path.
        let windows = MeetingTranscriptFormat.windows(
            forLines: lines,
            budget: budgets.budget(for: configuration)
        )
        guard !windows.isEmpty else {
            throw AIAPIError.emptyGeneratedContent(context: "会议逐字稿")
        }

        if windows.count == 1 {
            return try await summarizeSingleWindow(windows[0], context: context, preserveUserEdits: preserveUserEdits, callbacks: callbacks)
        }

        return try await summarizeWindows(windows, context: context, checkpoint: checkpoint, preserveUserEdits: preserveUserEdits, callbacks: callbacks)
    }

    private func summarizeSingleWindow(
        _ window: TranscriptWindow, context: SummaryContext, preserveUserEdits: Bool, callbacks: Callbacks
    ) async throws -> MeetingSummary {
        await report(nil, to: callbacks.progress)
        let summary = try await summarizedWindow(
            window: window,
            windowLabel: nil,
            context: context,
            onLiveUpdate: callbacks.live
        )
        let finished = try await consolidated(summary, context: context)
        let merged = preserveUserEdits
            ? MeetingMinutesAlgorithm.merging(finished, preserving: context.record.summary)
            : finished
        await publish(
            finishedCheckpoint(
                fingerprint: context.fingerprint,
                chunkCount: 1,
                windows: [finished],
                finished: merged
            ),
            to: callbacks.checkpoint
        )
        return merged
    }

    private func summarizeWindows(
        _ windows: [TranscriptWindow], context: SummaryContext, checkpoint: MeetingSummaryCheckpoint?,
        preserveUserEdits: Bool, callbacks: Callbacks
    ) async throws -> MeetingSummary {
        let fingerprint = context.fingerprint
        let record = context.record
        let resumable = resumableCheckpoint(checkpoint, fingerprint: fingerprint, chunkCount: windows.count)
        var windowSummaries = resumable?.windowSummaries ?? []
        let completed = min(windowSummaries.count, windows.count)
        await report(
            Self.summaryProgress(
                completedChunks: completed,
                totalChunks: windows.count,
                completedSynthesisSteps: 0,
                totalSynthesisSteps: 1
            ),
            to: callbacks.progress
        )

        if completed < windows.count {
            windowSummaries = try await requestWindows(
                windows: windows,
                completed: completed,
                summaries: windowSummaries,
                context: context,
                callbacks: callbacks
            )
        }

        await report(
            Self.summaryProgress(
                completedChunks: windows.count,
                totalChunks: windows.count,
                completedSynthesisSteps: 0,
                totalSynthesisSteps: 1
            ),
            to: callbacks.progress
        )
        let outcome = try await reduce(
            summaries: windowSummaries,
            context: context,
            onLiveUpdate: callbacks.live
        )
        // A stitched overview is a concatenation by construction, so it is always outside
        // the preferred length. Asking the model to shorten it would be one more request
        // than the run that just failed could afford.
        let finished = outcome.isStitched
            ? outcome.summary
            : try await consolidated(outcome.summary, context: context)
        let merged = preserveUserEdits
            ? MeetingMinutesAlgorithm.merging(finished, preserving: record.summary)
            : finished
        await report(
            Self.summaryProgress(
                completedChunks: windows.count,
                totalChunks: windows.count,
                completedSynthesisSteps: 1,
                totalSynthesisSteps: 1
            ),
            to: callbacks.progress
        )
        await publish(
            finishedCheckpoint(
                fingerprint: fingerprint,
                chunkCount: windows.count,
                windows: windowSummaries,
                finished: merged
            ),
            to: callbacks.checkpoint
        )
        return merged
    }

    /// Extraction fills the first 80% of the bar. The merge uses the rest, and
    /// stops at 99 so 100% is reserved for the finished state.
    static func summaryProgress(
        completedChunks: Int,
        totalChunks: Int,
        completedSynthesisSteps: Int,
        totalSynthesisSteps: Int
    ) -> Double {
        let safeChunks = max(totalChunks, 1)
        let extraction = 0.8 * Double(min(max(completedChunks, 0), safeChunks)) / Double(safeChunks)
        let safeSteps = max(totalSynthesisSteps, 1)
        let synthesis = 0.19 * Double(min(max(completedSynthesisSteps, 0), safeSteps)) / Double(safeSteps)
        return min(0.99, extraction + synthesis)
    }

    static func extractJSONObject(_ raw: String) -> String {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = normalized.firstIndex(of: "{"),
              let end = normalized.lastIndex(of: "}"),
              start < end
        else {
            return normalized
        }
        return String(normalized[start ... end])
    }
}

extension MeetingSummaryService {
    // MARK: - One request

    /// Everything the model produced is already usable; the only thing worth a second call
    /// is an overview outside the requested length, and that second call carries nothing but
    /// the overview itself.
    private func consolidated(
        _ summary: MeetingSummary,
        context: SummaryContext
    ) async throws -> MeetingSummary {
        guard MeetingMinutesAlgorithm.summaryOutsidePreferredRange(summary.overview) else {
            return summary
        }
        return try await repairedOverview(summary, context: context)
    }

    /// A repair is cosmetic: if it fails, the minutes that already exist are kept. Cancelling
    /// is not a failure though — swallowing it would let a stopped run report itself as
    /// finished and overwrite the state the user just asked for.
    private func repairedOverview(
        _ summary: MeetingSummary,
        context: SummaryContext
    ) async throws -> MeetingSummary {
        let content: String
        do {
            content = try await api.stream(
                prompt: AIChatPrompt(system: Self.overviewRepairSystemPrompt, user: Self.overviewRepairPrompt(overview: summary.overview)),
                configuration: context.configuration,
                options: .meetingSummary,
                policy: policy,
                onEvent: { _ in }
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return summary
        }
        guard let overview = Self.repairedOverviewText(from: content) else {
            return summary
        }
        var repaired = summary
        repaired.overview = overview
        return repaired
    }

    /// Only a JSON answer counts. An answer that ignored the schema is not an overview, and
    /// storing it verbatim would put the model's chatter in the meeting's minutes.
    static func repairedOverviewText(from raw: String) -> String? {
        let extracted = extractJSONObject(raw)
        guard let data = extracted.data(using: .utf8),
              let draft = try? JSONDecoder().decode(MeetingMinutesAlgorithm.DraftMinutes.self, from: data),
              let text = (draft.summary ?? draft.overview)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty
        else {
            return nil
        }
        return text
    }

    /// One window, with the two retries that are worth paying for: a structurally unusable
    /// answer is asked for again, and a window the model cannot fit is split and merged.
    private func minutes(
        window: TranscriptWindow,
        windowLabel: String?,
        context: SummaryContext,
        onLiveUpdate: LiveHandler?
    ) async throws -> MeetingSummary {
        var correction: String?
        var lastResult: MeetingMinutesAlgorithm.ValidationResult?
        for attempt in 0 ..< 2 {
            do {
                let raw = try await streamed(
                    systemPrompt: Self.systemPrompt,
                    userPrompt: userPrompt(
                        context: context,
                        transcript: window.text,
                        windowLabel: windowLabel,
                        correction: correction
                    ),
                    context: context,
                    onLiveUpdate: onLiveUpdate
                )
                let result = try validate(raw, context: context)
                lastResult = result
                logDrops(result, meetingID: context.record.id)
                if attempt == 0, needsAnotherAnswer(result) {
                    correction = retryCorrection(for: result)
                    continue
                }
                return result.summary
            } catch is CancellationError {
                throw CancellationError()
            } catch is MeetingMinutesError {
                if attempt == 1 {
                    throw MeetingMinutesError.schemaRejected
                }
                correction = "输出不是规定的 JSON。"
            } catch let error as AIAPIError where error.isStreamInterruption {
                if attempt == 1 {
                    throw error
                }
                correction = "上一次请求没有返回完整结果，请重新输出完整的 JSON。"
            }
        }
        if let lastResult, lastResult.hasUsableMinutes {
            return lastResult.summary
        }
        throw MeetingMinutesError.schemaRejected
    }

    /// A window that does not fit the model is split and merged back together, and the
    /// lesson is remembered so the next meeting starts from a size the model accepts.
    private func summarizedWindow(
        window: TranscriptWindow,
        windowLabel: String?,
        context: SummaryContext,
        onLiveUpdate: LiveHandler? = nil
    ) async throws -> MeetingSummary {
        do {
            return try await minutes(
                window: window,
                windowLabel: windowLabel,
                context: context,
                onLiveUpdate: onLiveUpdate
            )
        } catch {
            let classified = MeetingMinutesError.classify(error)
            guard classified as? MeetingMinutesError == .tooLong else { throw error }
            let pieces = MeetingTranscriptFormat.split(window)
            guard pieces.count > 1 else { throw error }
            budgets.recordTooLong(estimatedTokens: window.estimatedTokens, for: context.configuration)
            JarvisLog.info(
                category: .meeting,
                event: "summary.window_split",
                fields: [
                    "meetingID": context.record.id.uuidString,
                    "estimatedTokens": String(window.estimatedTokens),
                    "pieces": String(pieces.count)
                ]
            )
            var summaries: [MeetingSummary] = []
            for (index, piece) in pieces.enumerated() {
                try await summaries.append(
                    minutes(
                        window: piece,
                        windowLabel: windowLabel.map { "\($0) 之 \(index + 1)/\(pieces.count)" }
                            ?? "第 \(index + 1)/\(pieces.count) 段",
                        context: context,
                        onLiveUpdate: nil
                    )
                )
            }
            let outcome = try await merged(
                pair: summaries.map { ReduceOutcome(summary: $0, isStitched: false) },
                context: context
            )
            return outcome.summary
        }
    }

    private func requestWindows(
        windows: [TranscriptWindow],
        completed: Int,
        summaries: [MeetingSummary],
        context: SummaryContext,
        callbacks: Callbacks
    ) async throws -> [MeetingSummary] {
        var summaries = summaries
        var completedPrefix = completed
        var nextIndex = completed
        var buffered: [Int: MeetingSummary] = [:]
        let total = windows.count
        try await withThrowingTaskGroup(of: (Int, MeetingSummary).self) { group in
            func enqueue() {
                guard nextIndex < total else { return }
                let index = nextIndex
                nextIndex += 1
                let window = windows[index]
                group.addTask { [self] in
                    let summary = try await summarizedWindow(
                        window: window,
                        windowLabel: "第 \(index + 1)/\(total) 段",
                        context: context
                    )
                    return (index, summary)
                }
            }

            let initialCount = min(Self.maxConcurrentSummaryRequests, total - completed)
            for _ in 0 ..< initialCount {
                enqueue()
            }

            for try await (index, summary) in group {
                buffered[index] = summary
                while let ready = buffered.removeValue(forKey: completedPrefix) {
                    summaries.append(ready)
                    completedPrefix += 1
                    var checkpoint = MeetingSummaryCheckpoint(
                        transcriptFingerprint: context.fingerprint,
                        stage: .extractingFacts,
                        completedChunkCount: completedPrefix,
                        totalChunkCount: total
                    )
                    checkpoint.windowSummaries = summaries
                    await publish(checkpoint, to: callbacks.checkpoint)
                    // Show what is already extracted instead of an empty pane.
                    if let combined = MeetingMinutesAlgorithm.combiningWindows(summaries) {
                        await send(.draft(combined), to: callbacks.live)
                    }
                    await report(
                        Self.summaryProgress(
                            completedChunks: completedPrefix,
                            totalChunks: total,
                            completedSynthesisSteps: 0,
                            totalSynthesisSteps: 1
                        ),
                        to: callbacks.progress
                    )
                }
                enqueue()
            }
        }
        return summaries
    }
}

extension MeetingSummaryService {
    /// A tree of merges rather than one merge of everything: each level is a short request,
    /// and the levels can run at the same time.
    private struct ReduceOutcome {
        var summary: MeetingSummary
        /// True when a merge did not run and the windows were joined instead.
        var isStitched: Bool
    }

    private func reduce(
        summaries: [MeetingSummary],
        context: SummaryContext,
        onLiveUpdate: LiveHandler?
    ) async throws -> ReduceOutcome {
        guard summaries.count > 1 else {
            let only = summaries.first
                ?? MeetingSummary(overview: "", actionItems: [])
            return ReduceOutcome(summary: only, isStitched: false)
        }
        var level = summaries.map { ReduceOutcome(summary: $0, isStitched: false) }
        var isTopLevel = true
        while level.count > 1 {
            var next: [ReduceOutcome] = []
            var index = 0
            while index < level.count {
                if index + 1 == level.count {
                    next.append(level[index])
                    index += 1
                    continue
                }
                let pair = [level[index], level[index + 1]]
                try await next.append(
                    merged(
                        pair: pair,
                        context: context,
                        onLiveUpdate: isTopLevel ? onLiveUpdate : nil
                    )
                )
                index += 2
            }
            level = next
            isTopLevel = false
        }
        return level[0]
    }

    private func merged(
        pair: [ReduceOutcome],
        context: SummaryContext,
        onLiveUpdate: LiveHandler? = nil
    ) async throws -> ReduceOutcome {
        do {
            let summary = try await requestMergedMinutes(
                summaries: pair.map(\.summary),
                context: context,
                onLiveUpdate: onLiveUpdate
            )
            return ReduceOutcome(summary: summary, isStitched: false)
        } catch {
            // Windows already succeeded. Only an empty account keeps those windows,
            // without inventing text.
            let classified = MeetingMinutesError.classify(error)
            if classified as? MeetingMinutesError == .quota,
               let stitched = MeetingMinutesAlgorithm.combiningWindows(pair.map(\.summary))
            {
                JarvisLog.info(
                    category: .meeting,
                    event: "summary.merge_quota_stitched",
                    fields: [
                        "meetingID": context.record.id.uuidString,
                        "windows": String(pair.count)
                    ]
                )
                return ReduceOutcome(summary: stitched, isStitched: true)
            }
            throw error
        }
    }

    private func requestMergedMinutes(
        summaries: [MeetingSummary],
        context: SummaryContext,
        onLiveUpdate: LiveHandler?
    ) async throws -> MeetingSummary {
        let payload = try summaries.enumerated().map { index, summary -> String in
            let data = try JSONEncoder().encode(MergePayload(summary, shortIDs: context.index.shortIDs))
            guard let json = String(data: data, encoding: .utf8) else { throw MeetingMinutesError.schemaRejected }
            return "第 \(index + 1) 段纪要：\n\(json)"
        }.joined(separator: "\n\n")

        var correction: String?
        var lastResult: MeetingMinutesAlgorithm.ValidationResult?
        for attempt in 0 ..< 2 {
            do {
                let raw = try await streamed(
                    systemPrompt: Self.systemPrompt,
                    userPrompt: """
                    下面是同一场会议按时间顺序切分后的纪要。请合并成一份。
                    不要丢掉中间段。同一事项只保留一次。evidence 里的 segment_id 和 keyword 必须原样保留。

                    \(payload)
                    \(correction.map { "\n上一次输出不合格：\($0)" } ?? "")
                    """,
                    context: context,
                    onLiveUpdate: onLiveUpdate
                )
                let result = try validate(raw, context: context)
                lastResult = result
                logDrops(result, meetingID: context.record.id)
                if attempt == 0, needsAnotherAnswer(result) {
                    correction = retryCorrection(for: result)
                    continue
                }
                return result.summary
            } catch is CancellationError {
                throw CancellationError()
            } catch is MeetingMinutesError {
                if attempt == 1 {
                    throw MeetingMinutesError.schemaRejected
                }
                correction = "输出不是规定的 JSON。"
            } catch let error as AIAPIError where error.isStreamInterruption {
                if attempt == 1 {
                    throw error
                }
                correction = "上一次请求没有返回完整结果，请重新输出完整的 JSON。"
            }
        }
        if let lastResult, lastResult.hasUsableMinutes {
            return lastResult.summary
        }
        throw MeetingMinutesError.schemaRejected
    }
}

/// What every request in one summarization run shares.
struct SummaryContext: Sendable {
    var record: MeetingRecord
    var configuration: AIAPIConfiguration
    var index: TranscriptIndex
    var fingerprint: String
    var speakerNames: [String]
}
