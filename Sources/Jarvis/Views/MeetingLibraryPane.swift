import SwiftUI

struct MeetingLibraryPane: View {
    @Environment(AppModel.self) private var app
    let records: [MeetingRecord]
    @Binding var query: String
    let isSearching: Bool
    let onDelete: (MeetingRecord) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                let filtering = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                HStack {
                    Text(filtering ? "搜索结果" : "会议记录")
                        .font(.system(size: 17, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    if filtering, isSearching {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(records.count, format: .number).font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if filtering {
                        Button("清除") { query = "" }.buttonStyle(.plain).foregroundStyle(.tint)
                    }
                }
                .padding(JarvisSpacing.panelInset)
                if records.isEmpty {
                    Text(filtering ? (isSearching ? "正在搜索逐字稿…" : "没有匹配项，试试其他关键词。") : "会议记录会按时间排列在这里。")
                        .font(JarvisTypography.secondary)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, JarvisSpacing.panelInset)
                } else {
                    LazyVStack(spacing: JarvisMetrics.sidebarItemSpacing) {
                        ForEach(records) { record in
                            MeetingLibraryRow(record: record, isSelected: app.selectedMeetingID == record.id) {
                                app.selectedMeetingID = record.id
                            }
                            .contextMenu {
                                Button("复制纪要") { app.copyMeetingMinutes(record) }
                                Button("导出 Markdown") { app.exportMeetingMarkdown(record) }
                                Button("导出 PDF") { app.exportMeetingPDF(record) }
                                Divider()
                                Button("删除会议", role: .destructive) { onDelete(record) }
                                    .disabled(
                                        record.status == .recording || app.meetingRecorder.isStopping
                                            || app.meetingFinalizingIDs.contains(record.id)
                                    )
                            }
                        }
                    }
                    .padding(.horizontal, JarvisMetrics.sidebarContentPadding)
                    .padding(.bottom, JarvisMetrics.sidebarContentPadding)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct MeetingLibraryRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let record: MeetingRecord
    let isSelected: Bool
    let action: () -> Void
    @State private var isHighlighted = false

    var body: some View {
        let accentColor = app.accentColorPreference.resolvedColor
        Button {
            withAnimation(
                JarvisMotion.animation(JarvisMotion.sidebarSelection, reduceMotion: reduceMotion), action
            )
        } label: {
            HStack(spacing: JarvisSpacing.controlGap) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(record.title)
                        .font(isSelected ? JarvisTypography.controlEmphasis : JarvisTypography.control)
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Text(record.createdAt, format: .dateTime.month().day())
                        Text("·")
                        Text(record.status.title)
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.9) : Color.secondary)
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(
                    MeetingRecordingStyle.formatDuration(
                        record.id == app.meetingCurrentRecordingID ? app.meetingElapsed : record.duration
                    )
                )
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                .fixedSize()
            }
            .frame(
                maxWidth: .infinity,
                minHeight: 54,
                maxHeight: 54,
                alignment: .leading
            )
            .padding(.horizontal, 13)
            .background {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(
                        isSelected
                            ? accentColor.opacity(0.82) : (isHighlighted ? JarvisMotion.hoverPillTint : .clear)
                    )
                    .scaleEffect(isSelected || isHighlighted ? 1 : 0.96)
            }
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .frame(
            maxWidth: .infinity,
            minHeight: 54,
            maxHeight: 54,
            alignment: .leading
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(JarvisMotion.animation(JarvisMotion.hover, reduceMotion: reduceMotion)) {
                isHighlighted = hovering
            }
        }
        .animation(
            JarvisMotion.animation(JarvisMotion.sidebarSelection, reduceMotion: reduceMotion),
            value: isSelected
        )
        .animation(
            JarvisMotion.animation(JarvisMotion.hover, reduceMotion: reduceMotion), value: isHighlighted
        )
        .accessibilityLabel("\(record.title)，\(record.status.title)，\(MeetingRecordingStyle.formatDuration(record.duration))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help("\(record.title) · \(record.status.title)")
    }
}
