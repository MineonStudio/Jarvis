import Foundation

enum MeetingSubtitleExport {
    static func srt(_ record: MeetingRecord) -> String {
        record.transcript.enumerated().map { index, segment in
            let name = record.speakers.first { $0.id == segment.speakerID }?.name ?? "未标注"
            return "\(index + 1)\n\(timestamp(segment.startTime)) --> \(timestamp(segment.endTime))\n\(name)：\(segment.text)\n"
        }.joined(separator: "\n")
    }

    private static func timestamp(_ time: Double) -> String {
        let ms = max(0, Int((time * 1000).rounded()))
        return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000)
    }
}
