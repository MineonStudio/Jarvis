import AppKit
import SwiftUI

private enum WallpaperScrollSpace {
    static let name = "wallpaper-scroll"
}

private enum WallpaperScrollTarget {
    static let top = "wallpaper-scroll-top"
}

private enum WallpaperScrollBehavior {
    static let backToTopThreshold = JarvisScrollToTop.visibilityThreshold
}

private struct WallpaperLoadMoreTriggerPreferenceKey: PreferenceKey {
    static let defaultValue = CGFloat.infinity

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct WallpaperView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var model = WallpaperViewModel()
    @StateObject private var previewController = WallpaperPreviewController()
    @State private var libraryMode: WallpaperLibraryMode = .online
    @State private var gridZoom: HistoryGridZoomLevel = .regular
    @State private var selection = GallerySelection<String>()
    @State private var toolbarAlignment = HistoryToolbarAlignment()
    @State private var deleteItem: WallpaperItem?
    @State private var tagInput = ""
    @State private var localQuery = ""
    @State private var customFilterPrompt: WallpaperCustomFilterPrompt?
    @State private var customFilterInput = ""
    @State private var shouldShowScrollToTop = false
    @State private var isLoadMoreScheduled = false

    var body: some View {
        JarvisContentArea(
            horizontalContentPadding: 0,
            bottomContentPadding: 0,
            leadingToolbar: {
                if libraryMode == .online {
                    WallpaperFilterToolbar(
                        model: model, toolbarAlignment: toolbarAlignment, customFilterInput: $customFilterInput,
                        customFilterPrompt: $customFilterPrompt, applyOnlineFilters: applyOnlineFilters
                    )
                } else {
                    JarvisToolbarPlaceholder(id: "wallpaper.local")
                }
            },
            trailingToolbar: {
                ToolbarItem(id: "wallpaper.grid-zoom", placement: .primaryAction) {
                    HistoryGridZoomControl(selection: $gridZoom)
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
                WallpaperLibraryToolbar(libraryMode: $libraryMode)
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(id: "wallpaper.tag-search", placement: .primaryAction) {
                    Group {
                        if libraryMode == .online {
                            ClipboardSearchField(
                                text: $tagInput,
                                placeholder: "搜索关键词或语法",
                                onSubmit: submitTag,
                                onClear: clearTag,
                                help: "输入关键词或 Wallhaven 高级条件：+标签表示必须包含，-标签表示排除，@用户名搜索上传者，type:jpg/png 筛选文件类型，id:数字搜索标签 ID，like:图片 ID 查找相似壁纸。",
                                accessibilityTitle: "壁纸搜索"
                            )
                        } else {
                            ClipboardSearchField(text: $localQuery, placeholder: "搜索名称、作者或尺寸")
                        }
                    }
                    .background(HistoryToolbarFrameProbe(alignment: toolbarAlignment, edge: .trailing))
                }
            },
            content: {
                GeometryReader { viewport in
                    ScrollViewReader { scrollProxy in
                        galleryScrollView(viewport: viewport, scrollProxy: scrollProxy)
                    }
                }
                .background(HistoryToolbarFrameProbe(alignment: toolbarAlignment, edge: .content))
            }
        )
        .confirmationDialog(
            "删除这张已下载壁纸？",
            isPresented: deleteDialogPresented,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                guard let deleteItem else { return }
                deleteWallpaper(deleteItem)
                self.deleteItem = nil
            }
            Button("取消", role: .cancel) {
                deleteItem = nil
            }
        } message: {
            Text("删除后无法恢复。")
        }
        .task {
            await model.refresh()
        }
        .onChange(of: libraryMode) { _, newMode in
            selection.clear()
            localQuery = ""
            if newMode == .online {
                refreshOnline()
            } else {
                model.refreshLibrary()
            }
        }
        .alert(
            customFilterPrompt?.title ?? "自定义筛选",
            isPresented: Binding(
                get: { customFilterPrompt != nil },
                set: {
                    if !$0 {
                        customFilterPrompt = nil
                    }
                }
            )
        ) {
            TextField(customFilterPrompt?.placeholder ?? "", text: $customFilterInput)
            Button("应用", action: applyCustomFilterPrompt)
                .disabled(!isCustomFilterInputValid)
            Button("取消", role: .cancel) { customFilterPrompt = nil }
        } message: {
            Text(customFilterPrompt?.message ?? "")
        }
        .onDisappear {
            previewController.dismiss()
        }
    }
}

private extension WallpaperView {
    // MARK: - 画廊

    private func galleryScrollView(
        viewport: GeometryProxy,
        scrollProxy: ScrollViewProxy
    ) -> some View {
        let availableWidth = max(1, viewport.size.width - toolbarAlignment.leadingInset - toolbarAlignment.trailingInset)
        return ScrollView {
            VStack(spacing: 0) {
                galleryList(availableWidth: availableWidth)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, toolbarAlignment.leadingInset)
            .padding(.trailing, toolbarAlignment.trailingInset)
            .padding(.bottom, HistoryGridMetrics.historyPanelInset)
            .galleryBackground(minHeight: viewport.size.height) { selection.clear() }
            .id(WallpaperScrollTarget.top)
        }
        .coordinateSpace(name: WallpaperScrollSpace.name)
        .onChange(of: localQuery) { _, _ in
            selection.clear()
            scrollProxy.scrollTo(WallpaperScrollTarget.top, anchor: .top)
        }
        .onChange(of: libraryMode) { _, _ in scrollProxy.scrollTo(WallpaperScrollTarget.top, anchor: .top) }
        .onChange(of: model.isLoading) { _, loading in
            if loading, libraryMode == .online {
                selection.clear()
                scrollProxy.scrollTo(WallpaperScrollTarget.top, anchor: .top)
            }
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.visibleRect.minY >= WallpaperScrollBehavior.backToTopThreshold
        } action: { _, shouldShow in
            shouldShowScrollToTop = shouldShow
        }
        .onPreferenceChange(WallpaperLoadMoreTriggerPreferenceKey.self) { triggerY in
            guard model.hasNextPage,
                  !model.isLoadingMore,
                  !isLoadMoreScheduled,
                  triggerY.isFinite,
                  triggerY <= viewport.size.height + 160
            else {
                return
            }
            loadMore()
        }
        .overlay(alignment: .bottomTrailing) {
            if shouldShowScrollToTop {
                scrollToTopButton(scrollProxy: scrollProxy)
            }
        }
    }

    private var visibleWallpapers: [WallpaperItem] {
        switch libraryMode {
        case .online: model.items
        case .favorites: localResults(model.favorites)
        case .downloaded: localResults(model.library)
        }
    }

    private func localResults(_ items: [WallpaperItem]) -> [WallpaperItem] {
        localQuery.isEmpty ? items : items.filter { $0.matchesLibraryQuery(localQuery) }
    }

    private func preview(_ item: WallpaperItem) {
        previewController.show(
            imageURL: model.localURL(for: item) ?? item.originalURL,
            itemID: item.id,
            onFailure: { app.showToast(JarvisFeedbackCopy.originalImageLoadFailed) }
        )
    }

    @ViewBuilder
    private func galleryList(availableWidth: CGFloat) -> some View {
        switch libraryMode {
        case .online:
            onlineGallery(availableWidth: availableWidth)
        case .downloaded:
            gallery(
                items: visibleWallpapers,
                availableWidth: availableWidth,
                emptyTitle: "还没有已下载壁纸",
                emptyMessage: "从在线图库下载壁纸后，会在这里长期保留。",
                showsDelete: true,
                onDelete: { deleteItem = $0 }
            )
        case .favorites:
            gallery(
                items: visibleWallpapers,
                availableWidth: availableWidth,
                emptyTitle: "还没有收藏壁纸",
                emptyMessage: "将指针移到壁纸卡片上，点击心形按钮即可收藏。"
            )
        }
    }

    private func scrollToTopButton(scrollProxy: ScrollViewProxy) -> some View {
        Button {
            withAnimation(
                JarvisMotion.animation(
                    JarvisMotion.content,
                    reduceMotion: reduceMotion
                )
            ) {
                scrollProxy.scrollTo(WallpaperScrollTarget.top, anchor: .top)
            }
        } label: {
            Label("返回顶部", systemImage: "arrow.up")
        }
        .buttonStyle(JarvisSecondaryButtonStyle())
        .accessibilityLabel("返回壁纸列表顶部")
        .padding(.trailing, JarvisSpacing.cardInset)
        .padding(.bottom, JarvisSpacing.cardInset)
    }

    @ViewBuilder
    private func onlineGallery(availableWidth: CGFloat) -> some View {
        if model.isLoading, model.items.isEmpty {
            JarvisInlineLoadingState()
                .frame(maxWidth: .infinity, minHeight: 250)
        } else if let errorMessage = model.errorMessage, model.items.isEmpty {
            WallpaperErrorState(message: errorMessage, retry: refreshOnline)
        } else {
            gallery(
                items: model.items,
                availableWidth: availableWidth,
                emptyTitle: "没有找到壁纸",
                emptyMessage: "换一个分辨率、比例或标签试试。"
            )

            if model.hasNextPage {
                GeometryReader { proxy in
                    Color.clear
                        .preference(
                            key: WallpaperLoadMoreTriggerPreferenceKey.self,
                            value: proxy.frame(in: .named(WallpaperScrollSpace.name)).minY
                        )
                }
                .frame(height: 1)
                .id("wallpaper-load-more-trigger-\(model.items.count)")
                .accessibilityHidden(true)

                WallpaperLoadMoreButton(
                    isLoading: model.isLoadingMore,
                    errorMessage: model.loadMoreErrorMessage,
                    action: loadMore
                )
            }
        }
    }

    @ViewBuilder
    private func gallery(
        items: [WallpaperItem],
        availableWidth: CGFloat,
        emptyTitle: String,
        emptyMessage: String,
        showsDelete: Bool = false,
        onDelete: @escaping (WallpaperItem) -> Void = { _ in }
    ) -> some View {
        if items.isEmpty {
            JarvisEmptyState(
                icon: "photo.on.rectangle.angled",
                title: localQuery.isEmpty ? emptyTitle : "没有匹配的壁纸",
                message: localQuery.isEmpty ? emptyMessage : "试试作者名、图片名称或 1920x1080 这样的尺寸。"
            )
        } else {
            WallpaperGrid(
                items: items,
                availableWidth: availableWidth,
                gridZoom: gridZoom,
                selection: $selection,
                imageURL: { model.localURL(for: $0) ?? $0.previewURL },
                isDownloading: { model.isDownloading($0) },
                isPreviewLoading: { previewController.isLoading(itemID: $0.id) },
                onDoubleClick: preview,
                onSet: setWallpaper,
                isApplied: { model.isApplied($0) },
                onToggleFavorite: toggleFavorite,
                showsDelete: showsDelete,
                onDelete: onDelete
            )
            .galleryKeys(selection: $selection) { id in
                if let item = items.first(where: { $0.id == id }) {
                    preview(item)
                }
            }
            .onChange(of: items.map(\.id)) { _, ids in selection.retain(ids.contains) }
        }
    }
}

private extension WallpaperView {
    private var deleteDialogPresented: Binding<Bool> {
        Binding(
            get: { deleteItem != nil },
            set: { isPresented in
                if !isPresented {
                    deleteItem = nil
                }
            }
        )
    }

    private func refreshOnline() {
        guard libraryMode == .online else { return }
        Task {
            await model.refresh()
        }
    }

    private func loadMore() {
        guard libraryMode == .online,
              !model.isLoadingMore,
              !isLoadMoreScheduled
        else {
            return
        }
        isLoadMoreScheduled = true
        Task {
            await model.loadMore()
            isLoadMoreScheduled = false
        }
    }

    private func applyOnlineFilters() {
        guard libraryMode == .online else { return }
        refreshOnline()
    }

    private func submitTag() {
        let tag = tagInput.trimmingCharacters(in: .whitespacesAndNewlines)
        tagInput = tag
        model.selectedTag = tag
        if libraryMode == .online {
            applyOnlineFilters()
        } else {
            libraryMode = .online
        }
    }

    private func clearTag() {
        tagInput = ""
        model.selectedTag = ""
        applyOnlineFilters()
    }

    private var isCustomFilterInputValid: Bool {
        guard let customFilterPrompt else { return false }
        let value = customFilterInput.trimmingCharacters(in: .whitespacesAndNewlines)
        switch customFilterPrompt {
        case .randomSeed:
            return value.count == 6 && value.utf8.allSatisfy {
                (48 ... 57).contains($0) || (65 ... 90).contains($0) || (97 ... 122).contains($0)
            }
        }
    }

    private func applyCustomFilterPrompt() {
        guard let customFilterPrompt, isCustomFilterInputValid else { return }
        let value = customFilterInput.trimmingCharacters(in: .whitespacesAndNewlines)
        switch customFilterPrompt {
        case .randomSeed:
            model.randomSeed = value
        }
        self.customFilterPrompt = nil
        applyOnlineFilters()
    }

    private func setWallpaper(_ item: WallpaperItem, target: WallpaperSettingTarget) {
        Task {
            let message = await model.downloadAndApply(item, target: target)
            app.showToast(message)
        }
    }

    private func toggleFavorite(_ item: WallpaperItem) {
        guard let updatedItem = model.toggleFavorite(item) else {
            app.showToast(JarvisFeedbackCopy.favoriteFailed)
            return
        }
        app.showToast(updatedItem.isFavorite ? JarvisFeedbackCopy.favorited : JarvisFeedbackCopy.unfavorited)
    }

    private func deleteWallpaper(_ item: WallpaperItem) {
        guard model.delete(item) else {
            app.showToast(JarvisFeedbackCopy.deleteFailed)
            return
        }
        app.showToast(JarvisFeedbackCopy.deleted)
    }
}
