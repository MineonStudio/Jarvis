import Foundation

extension MeetingSummaryService {
    // MARK: - Prompts

    struct MergePayload: Encodable {
        struct Point: Encodable {
            var id: String
            var title: String
            var detail: String
            var evidence: [Evidence]
        }

        struct Todo: Encodable {
            var id: String
            var task: String
            var owner: String?
            var due: String?
            var evidence: [Evidence]
        }

        struct Evidence: Encodable {
            var segment_id: String
            var keyword: String
        }

        var summary: String
        var points: [Point]
        var todos: [Todo]

        init(_ summary: MeetingSummary, shortIDs: [UUID: String]) {
            self.summary = summary.overview
            func evidence(_ items: [MeetingEvidence]) -> [Evidence] {
                items.map { item in
                    Evidence(
                        segment_id: shortIDs[item.segmentID] ?? item.segmentID.uuidString,
                        keyword: item.quote
                    )
                }
            }
            points = summary.points.map { point in
                Point(
                    id: point.id,
                    title: point.title,
                    detail: point.detail,
                    evidence: evidence(point.evidence)
                )
            }
            todos = summary.actionItems.map { item in
                Todo(
                    id: item.id.uuidString,
                    task: item.task,
                    owner: item.owner.isEmpty ? nil : item.owner,
                    due: item.dueDate.isEmpty ? nil : item.dueDate,
                    evidence: evidence(item.evidence)
                )
            }
        }
    }

    static let systemPrompt = """
    你是会议纪要编辑。只根据给出的逐字稿写中文纪要。禁止补充逐字稿里没有的事实、人名、数字、日期或结论。
    只输出一个 JSON 对象，不要 Markdown，不要解释。

    {
      "summary": "用一句话概括会议最重要的结论",
      "points": [
        {
          "id": "P1",
          "title": "这个议题的结论或分歧",
          "detail": "展开说明，不能加入逐字稿没有的事实",
          "evidence": [
            {"segment_id": "S12", "keyword": "该片段里的一个关键词"}
          ]
        }
      ],
      "todos": [
        {
          "id": "T1",
          "task": "一句完整、可执行的待办",
          "owner": null,
          "due": null,
          "owner_missing": "未指定",
          "due_missing": "未提及",
          "evidence": [
            {"segment_id": "S12", "keyword": "该片段里的一个关键词"}
          ]
        }
      ]
    }

    规则：
    - 逐字稿每一行的开头是片段编号，形如 [S12]。segment_id 必须是行首那个编号，不要自己编号。
    - evidence 只写 segment_id 和 keyword。keyword 是这一段里连续出现的两到八个字，用来定位原话，不要抄整句，也不要改写。
    - 每个 point 和每个 todo 至少一条 evidence，而且 keyword 必须真的出现在该片段里。
    - title 和 detail 可以归纳，但不能加入输入里没有的事实。
    - 待办写成完整任务，不要照抄半句口头语，也不要把没有答应要做的话写成待办。
    - owner 只能使用逐字稿、keyword 或说话人显示名里出现过的名字。没有明确负责人时 owner 为 null，owner_missing 为「未指定」。不要猜测或编造人名。
    - 没有明确期限时 due 为 null，due_missing 为「未提及」。「待会」「回头」「尽快」不是期限。
    - 相对时间保留原话，例如「下周三」，不要改成你自己推算的日期。
    - 按议题整理讨论；已拍板的事项以「决议：」开头，未解决的问题以「待定与风险：」开头。
    - 讨论要点写结论和分歧。不要把寒暄、确认能否听到、卡顿、散会写成要点。
    - 没有依据的 point 或 todo 不要输出。
    """

    static let overviewRepairSystemPrompt = """
    你负责把一段会议概要改写到规定长度。只改写给出的概要，不要新增原文没有的事实、人名、数字或日期。
    只输出一个 JSON 对象，不要 Markdown，不要解释：{"summary": "改写后的概要"}
    """

    static func overviewRepairPrompt(overview: String) -> String {
        let range = MeetingMinutesAlgorithm.summaryCharacterRange
        let payload = (try? JSONSerialization.data(
            withJSONObject: ["summary": overview],
            options: [.withoutEscapingSlashes]
        )).flatMap { String(data: $0, encoding: .utf8) } ?? overview
        return """
        下面这段会议概要不符合长度要求，请改写。
        要求：\(range.lowerBound) 到 \(range.upperBound) 字，保留原意，不要新增事实。

        \(payload)
        """
    }

    func userPrompt(
        context: SummaryContext,
        transcript: String,
        windowLabel: String?,
        correction: String?
    ) -> String {
        let scope = windowLabel.map { "这是会议的\($0)，只根据这一段写。" } ?? "这是完整逐字稿。"
        // The correction goes last: anything before it stays a stable prefix, which is what
        // providers with prompt caching charge the least for.
        return """
        会议：\(context.record.title)
        会议日期：\(context.record.createdAt.formatted(date: .numeric, time: .omitted))
        说话人：\(context.speakerNames.joined(separator: "、"))
        术语与人名：\(MeetingRecordingPreferences.hotwords)
        术语只用于纠正纪要中的同音错字，不据此补充事实。引用 keyword 仍保留逐字稿原文。
        \(scope)

        逐字稿每一行的格式是 [片段编号] 说话人：原文
        \(transcript)
        \(correction.map { "\n上一次输出不合格：\($0) 请按 schema 重写。" } ?? "")
        """
    }
}
