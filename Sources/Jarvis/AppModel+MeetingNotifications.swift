import Foundation

extension AppModel {
    func noteMeetingTranscriptReady(_ record: MeetingRecord) {
        notifications.submitMeeting(
            id: record.id,
            title: record.title,
            body: "转写已完成",
            identifier: "meeting-transcript-\(record.id.uuidString)"
        )
    }

    func noteMeetingSummaryReady(_ record: MeetingRecord) {
        showToast(JarvisFeedbackCopy.summaryReady)
        notifications.submitMeeting(
            id: record.id,
            title: record.title,
            body: "总结已生成",
            identifier: "meeting-summary-\(record.id.uuidString)"
        )
    }

    func noteMeetingProcessingFailure(recordID: UUID, hasTranscript: Bool) {
        let title = meetingRecords.first { $0.id == recordID }?.title ?? ""
        notifications.submitMeeting(
            id: recordID,
            title: title,
            body: hasTranscript ? "总结失败" : "转写失败",
            identifier: "meeting-failure-\(recordID.uuidString)"
        )
    }

    func noteMeetingRecordingIncomplete(_ record: MeetingRecord) {
        notifications.submitMeeting(
            id: record.id,
            title: record.title,
            body: "录音未完整保存",
            identifier: "meeting-incomplete-\(record.id.uuidString)"
        )
    }

    func noteMeetingDiskLow(_ recordingID: UUID) {
        showToast("磁盘剩余空间不足 512MB，录音可能写不完整")
        notifications.submitMeeting(
            id: recordingID,
            title: "",
            body: "磁盘剩余空间不足，录音可能写不完整",
            identifier: "meeting-disk-\(recordingID.uuidString)"
        )
    }
}
