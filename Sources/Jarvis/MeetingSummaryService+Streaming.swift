import Foundation

extension MeetingSummaryService {
    /// Every model call goes through here: streamed, with events handed to the live view.
    func streamed(
        systemPrompt: String,
        userPrompt: String,
        context: SummaryContext,
        onLiveUpdate: LiveHandler?
    ) async throws -> String {
        // Everything the assembler shows is a preview. What comes back here is parsed in
        // full and validated again, and that is what ends up stored.
        let assembler = MinutesStreamAssembler(
            context: context,
            onUpdate: onLiveUpdate
        )
        return try await api.stream(
            prompt: AIChatPrompt(system: systemPrompt, user: userPrompt),
            configuration: context.configuration,
            options: .meetingSummary,
            policy: policy,
            onEvent: { assembler.handle($0) }
        )
    }

    // MARK: - Validation

    func validate(
        _ raw: String,
        context: SummaryContext
    ) throws -> MeetingMinutesAlgorithm.ValidationResult {
        let extracted = Self.extractJSONObject(raw)
        guard let data = extracted.data(using: .utf8) else {
            throw MeetingMinutesError.schemaRejected
        }
        let draft: MeetingMinutesAlgorithm.DraftMinutes
        do {
            draft = try JSONDecoder().decode(MeetingMinutesAlgorithm.DraftMinutes.self, from: data)
        } catch {
            throw MeetingMinutesError.schemaRejected
        }
        return MeetingMinutesAlgorithm.validate(
            draft,
            transcript: context.record.transcript,
            speakers: context.record.speakers,
            meetingDate: context.record.createdAt
        )
    }

    /// Only a materially unusable answer is worth another full request. A length complaint
    /// is not: it is cheaper to rewrite the overview alone than to re-read the transcript.
    func needsAnotherAnswer(_ result: MeetingMinutesAlgorithm.ValidationResult) -> Bool {
        result.summary.overview.isEmpty || result.droppedAllCitedItems
    }

    func retryCorrection(for result: MeetingMinutesAlgorithm.ValidationResult) -> String {
        if result.summary.overview.isEmpty {
            return "缺少 summary。"
        }
        if result.droppedAllCitedItems {
            return "evidence 的 segment_id 必须是逐字稿行首的编号，keyword 必须是该片段里连续出现的原文。"
        }
        return "输出必须是规定的 JSON。"
    }

    func logDrops(_ result: MeetingMinutesAlgorithm.ValidationResult, meetingID: UUID) {
        guard !result.log.droppedPointIDs.isEmpty || !result.log.droppedTodoIDs.isEmpty else { return }
        JarvisLog.info(
            category: .meeting,
            event: "summary.dropped_items",
            fields: [
                "meetingID": meetingID.uuidString,
                "points": result.log.droppedPointIDs.joined(separator: ","),
                "todos": result.log.droppedTodoIDs.joined(separator: ",")
            ]
        )
    }
}

/// Turns the streamed answer into a summary the view can show while it is still arriving.
///
/// Items are validated as they complete, using the same rules the final parse uses, so what
/// the user reads mid-stream is what they keep unless the finished document disagrees.
private final class MinutesStreamAssembler: @unchecked Sendable {
    private static let emitInterval: TimeInterval = 0.12

    private let context: SummaryContext
    private let onUpdate: MeetingSummaryService.LiveHandler?
    private let actionContext: MeetingMinutesAlgorithm.ActionContext
    private let lock = NSLock()

    private var decoder = MeetingMinutesStreamDecoder()
    private var overview = ""
    private var points: [MeetingDiscussionPoint] = []
    private var actionItems: [MeetingActionItem] = []
    private var reportedThinking = false
    private var lastEmit: TimeInterval = 0

    init(context: SummaryContext, onUpdate: MeetingSummaryService.LiveHandler?) {
        self.context = context
        self.onUpdate = onUpdate
        actionContext = MeetingMinutesAlgorithm.ActionContext(
            index: context.index,
            allowedOwnerText: (context.record.transcript.map(\.text) + context.speakerNames).joined(separator: "\n"),
            speakerNames: context.speakerNames
        )
    }

    func handle(_ event: AIStreamEvent) {
        var update: MeetingSummaryLiveUpdate?
        lock.lock()
        switch event {
        case .reasoning:
            if !reportedThinking {
                reportedThinking = true
                update = .thinking
            }
        case let .content(text):
            var sawItem = false
            for decoded in decoder.feed(text) {
                switch decoded {
                case let .overviewDelta(chunk):
                    overview += chunk
                case .overviewRestarted:
                    overview = ""
                case let .pointCompleted(json):
                    sawItem = appendPoint(json) || sawItem
                case let .todoCompleted(json):
                    sawItem = appendActionItem(json) || sawItem
                }
            }
            let now = ProcessInfo.processInfo.systemUptime
            if sawItem || now - lastEmit >= Self.emitInterval {
                lastEmit = now
                update = .draft(snapshot())
            }
        }
        lock.unlock()
        guard let update else { return }
        deliver(update)
    }

    private func appendPoint(_ json: String) -> Bool {
        guard let data = json.data(using: .utf8),
              let draft = try? JSONDecoder().decode(MeetingMinutesAlgorithm.DraftPoint.self, from: data)
        else { return false }
        let identifier = draft.id?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = "P\(points.count + 1)"
        guard let point = MeetingMinutesAlgorithm.makePoint(
            draft,
            identifier: (identifier?.isEmpty == false ? identifier : nil) ?? fallback,
            index: context.index
        ) else { return false }
        points.append(point)
        return true
    }

    private func appendActionItem(_ json: String) -> Bool {
        guard let data = json.data(using: .utf8),
              let draft = try? JSONDecoder().decode(MeetingMinutesAlgorithm.DraftTodo.self, from: data)
        else { return false }
        guard let item = MeetingMinutesAlgorithm.makeActionItem(
            draft,
            context: actionContext,
            meetingDate: context.record.createdAt,
            calendar: .current
        ) else { return false }
        actionItems.append(item)
        return true
    }

    private func snapshot() -> MeetingSummary {
        MeetingSummary(
            overview: overview,
            actionItems: actionItems,
            points: points
        )
    }

    private func deliver(_ update: MeetingSummaryLiveUpdate) {
        guard let onUpdate else { return }
        Task { @MainActor in
            onUpdate(update)
        }
    }
}
