import AppKit
import SwiftUI

struct ScreenRecordingView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection = GallerySelection<UUID>()
    @FocusState private var isHistoryFocused: Bool
    @State private var gridZoom: HistoryGridZoomLevel = .regular
    @State private var toolbarAlignment = HistoryToolbarAlignment()
    @State private var selectedTimeFilter: ScreenshotTimeFilter = .threeDays
    @State private var pendingDelete: ScreenRecordingRecord?
    @State private var applyingPendingRecording = false
    private var recorder: ScreenRecordingCoordinator {
        app.screenRecording
    }

    private var filteredRecords: [ScreenRecordingRecord] {
        recorder.records.filter {
            $0.completed && selectedTimeFilter.matches(date: $0.createdAt)
        }
    }

    private var selectedRecord: ScreenRecordingRecord? {
        guard let selectedRecordID = selection.selectedID else { return nil }
        return filteredRecords.first { $0.id == selectedRecordID }
    }

    var body: some View {
        JarvisContentArea(
            horizontalContentPadding: 0,
            bottomContentPadding: 0,
            leadingToolbar: {
                ScreenshotTimeFilterBar(selectedFilter: $selectedTimeFilter, alignment: toolbarAlignment)
            },
            trailingToolbar: {
                ToolbarSpacer(.fixed, placement: .automatic)
                JarvisToolbarAction(
                    id: "screen-recording.create", title: "新建录制",
                    isEnabled: !recorder.isActive, action: { recorder.present() }
                )
                ToolbarSpacer(.fixed, placement: .automatic)
                ToolbarItem(id: "screen-recording.grid-zoom", placement: .automatic) {
                    HistoryGridZoomControl(selection: $gridZoom)
                }
                ToolbarSpacer(.fixed, placement: .automatic)
                ToolbarItem(id: "screen-recording.actions", placement: .automatic) {
                    actionToolbar
                        .background(HistoryToolbarFrameProbe(alignment: toolbarAlignment, edge: .trailing))
                }
            },
            content: {
                content
                    .background(HistoryToolbarFrameProbe(alignment: toolbarAlignment, edge: .content))
            }
        )
        .onAppear(perform: focusPendingRecording)
        .onChange(of: recorder.pendingRecordID) { _, _ in
            focusPendingRecording()
        }
        .onChange(of: selectedTimeFilter) { _, _ in
            guard applyingPendingRecording || recorder.pendingRecordID != nil else {
                selection.clear()
                return
            }
            focusPendingRecording()
            applyingPendingRecording = false
        }
        .onChange(of: filteredRecords.map(\.id)) { _, ids in
            focusPendingRecording()
            selection.retain(ids.contains)
        }
        .confirmationDialog("删除这段屏幕录制？", isPresented: Binding(get: { pendingDelete != nil }, set: {
            if !$0 {
                pendingDelete = nil
            }
        })) {
            Button("移到废纸篓并删除记录", role: .destructive) {
                if let record = pendingDelete {
                    recorder.delete(record)
                }; pendingDelete = nil
            }
        } message: { Text("视频会移到废纸篓，录制记录与恢复片段会被删除。") }
    }

    private func focusPendingRecording() {
        guard let pendingID = recorder.pendingRecordID else { return }
        guard let record = recorder.records.first(where: { $0.id == pendingID && $0.completed }) else { return }
        if !selectedTimeFilter.matches(date: record.createdAt) {
            applyingPendingRecording = true
            selectedTimeFilter = .all
            return
        }
        selection.select(pendingID)
        recorder.pendingRecordID = nil
    }

    private var actionToolbar: some View {
        HStack(spacing: JarvisSpacing.hairline) {
            JarvisToolbarIconButton(
                systemName: "eye",
                help: "查看",
                isEnabled: selectedRecord?.exists == true
            ) {
                guard let selectedRecord else { return }
                open(selectedRecord)
            }
            .accessibilityLabel("查看")
            JarvisToolbarIconButton(
                systemName: "doc.on.doc",
                help: "复制",
                isEnabled: selectedRecord?.exists == true
            ) {
                guard let selectedRecord else { return }
                copy(selectedRecord)
            }
            .accessibilityLabel("复制")
            JarvisToolbarIconButton(
                systemName: "trash",
                help: "删除",
                tint: .red.opacity(0.82),
                isEnabled: selectedRecord != nil
            ) {
                pendingDelete = selectedRecord
            }
            .accessibilityLabel("删除")
        }
        .padding(.horizontal, JarvisToolbarMetrics.iconClusterPadding)
        .frame(height: HistoryGridMetrics.topControlHeight)
    }

    private var content: some View {
        VStack(spacing: JarvisSpacing.itemGap) {
            if let message = recorder.message {
                HStack(alignment: .top) {
                    Image(systemName: "info.circle")
                    Text(message).font(.callout).textSelection(.enabled)
                    Spacer()
                    Button { recorder.message = nil } label: { Image(systemName: "xmark") }.buttonStyle(JarvisContentPlainButtonStyle())
                }.padding(JarvisSpacing.rowInset).jarvisPanelBackground(cornerRadius: 10)
                    .padding(.leading, toolbarAlignment.leadingInset)
                    .padding(.trailing, toolbarAlignment.trailingInset)
            }
            if !recorder.recoverableRecords.isEmpty {
                recoverySection
                    .padding(.leading, toolbarAlignment.leadingInset)
                    .padding(.trailing, toolbarAlignment.trailingInset)
            }
            let hasHistory = recorder.records.contains { $0.completed }
            if filteredRecords.isEmpty {
                JarvisEmptyState(
                    icon: hasHistory ? "calendar" : "video",
                    title: hasHistory ? "这段时间没有录屏" : "还没有录屏",
                    message: hasHistory ? "选择“全部时间”即可查看所有录屏。" : "点击顶部的「新建录制」选择录制范围，完成后可在这里回看。"
                )
                .padding(.leading, toolbarAlignment.leadingInset)
                .padding(.trailing, toolbarAlignment.trailingInset)
                Spacer(minLength: 0)
            } else {
                historyGrid
                    .transition(JarvisMotion.contentTransition(reduceMotion: reduceMotion))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(JarvisMotion.animation(JarvisMotion.content, reduceMotion: reduceMotion), value: selectedTimeFilter)
        .animation(JarvisMotion.animation(JarvisMotion.content, reduceMotion: reduceMotion), value: filteredRecords.map(\.id))
    }

    private var historyGrid: some View {
        GeometryReader { viewport in
            let width = viewport.size.width - toolbarAlignment.leadingInset - toolbarAlignment.trailingInset
            ScrollView {
                FixedRatioGallery(
                    items: filteredRecords,
                    availableWidth: width,
                    targetWidth: gridZoom.cardWidth,
                    card: { record, size in
                        ScreenRecordingHistoryCard(
                            record: record,
                            thumbnail: recorder.repository.thumbnail(record.id),
                            isSelected: selection.selectedID == record.id,
                            cardSize: size,
                            enablesHoverZoom: gridZoom.enablesHoverZoom,
                            onClick: { count in
                                GallerySelection.handleClick(count, on: record.id, selection: $selection) {
                                    previewFromCard(record)
                                }
                                isHistoryFocused = true
                            },
                            onSelect: {
                                selection.toggle(record.id)
                                isHistoryFocused = true
                            },
                            onPlay: { previewFromCard(record) },
                            onCopy: { copy(record) }
                        )
                        .equatable()
                        .contextMenu { actions(record) }
                    }
                )
                .padding(.leading, toolbarAlignment.leadingInset)
                .padding(.trailing, toolbarAlignment.trailingInset)
                .padding(.bottom, HistoryGridMetrics.historyPanelInset)
                .galleryBackground(minHeight: viewport.size.height) { selection.clear() }
            }
            .focusable()
            .focusEffectDisabled()
            .focused($isHistoryFocused)
            .onKeyPress(.escape) {
                let hadSelection = selection.selectedID != nil
                selection.clear()
                return hadSelection ? .handled : .ignored
            }
            .onKeyPress(keys: [.return, .space]) { key in
                guard key.modifiers.isEmpty else { return .ignored }
                guard let selectedRecord, selectedRecord.exists else { return .ignored }
                open(selectedRecord)
                return .handled
            }
        }
        .animation(JarvisMotion.animation(JarvisMotion.content, reduceMotion: reduceMotion), value: gridZoom)
    }

    private func previewFromCard(_ record: ScreenRecordingRecord) {
        isHistoryFocused = true
        open(record)
    }

    private var recoverySection: some View {
        VStack(alignment: .leading, spacing: JarvisSpacing.itemGap) {
            Label("未完成的录制 · 已保留临时片段", systemImage: "arrow.counterclockwise.circle").font(.headline)
            ForEach(recorder.recoverableRecords) { record in
                HStack {
                    Text(JarvisHistoryDateFormatting.string(from: record.createdAt)).lineLimit(1)
                    Spacer()
                    if record.exists {
                        Button("查看已输出文件") { NSWorkspace.shared.open(record.fileURL) }
                    }
                    Button("恢复") { Task { await recorder.recover(record) } }
                    Button("另存恢复…") { Task { await recorder.relocateAndRecover(record) } }
                    Button(role: .destructive) { pendingDelete = record } label: { Image(systemName: "trash") }
                }.disabled(recorder.isActive)
            }
        }.padding(JarvisSpacing.rowInset).jarvisPanelBackground(cornerRadius: 12)
    }

    @ViewBuilder
    private func actions(_ record: ScreenRecordingRecord) -> some View {
        Button("播放") { open(record) }.disabled(!record.exists)
        Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([record.fileURL]) }.disabled(!record.exists)
        if !record.exists {
            Button("重新定位文件…") { Task { await recorder.locate(record) } }
        }
        Button("复制") { copy(record) }.disabled(!record.exists)
        Divider()
        Button("删除", role: .destructive) { pendingDelete = record }
    }

    private func open(_ record: ScreenRecordingRecord) {
        if record.exists {
            recorder.videoPreviewController.show(url: record.fileURL)
        } else {
            recorder.message = "文件不存在或已被移动：\(record.filePath)"
        }
    }

    private func copy(_ record: ScreenRecordingRecord) {
        guard record.exists else {
            recorder.message = "文件不存在或已被移动：\(record.filePath)"
            return
        }
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.writeObjects([record.fileURL as NSURL]) {
            app.showToast("已复制视频")
        }
    }
}
