import AppKit
import SwiftUI

struct WallpaperLoadMoreButton: View {
    let isLoading: Bool
    let errorMessage: String?
    let action: () -> Void

    var body: some View {
        if isLoading {
            JarvisInlineLoadingState()
                .frame(maxWidth: .infinity)
                .padding(.top, HistoryGridMetrics.clipboardGridSpacing)
        } else {
            Button(action: action) {
                if errorMessage != nil {
                    Label("重试", systemImage: "arrow.clockwise")
                } else {
                    Label("加载更多", systemImage: "arrow.down.circle")
                }
            }
            .buttonStyle(JarvisSecondaryButtonStyle())
            .frame(maxWidth: .infinity)
            .padding(.top, HistoryGridMetrics.clipboardGridSpacing)
        }
    }
}

struct WallpaperGrid: View {
    let items: [WallpaperItem]
    let availableWidth: CGFloat
    let gridZoom: HistoryGridZoomLevel
    @Binding var selection: GallerySelection<String>
    let imageURL: (WallpaperItem) -> URL
    let isDownloading: (WallpaperItem) -> Bool
    let isPreviewLoading: (WallpaperItem) -> Bool
    let onDoubleClick: (WallpaperItem) -> Void
    let onSet: (WallpaperItem, WallpaperSettingTarget) -> Void
    let isApplied: (WallpaperItem) -> Bool
    let onToggleFavorite: (WallpaperItem) -> Void
    let showsDelete: Bool
    let onDelete: (WallpaperItem) -> Void

    var body: some View {
        JustifiedGallery(
            items: items, availableWidth: availableWidth,
            scale: gridZoom.cardWidth / HistoryGridZoomLevel.regular.cardWidth,
            aspectRatio: { JustifiedGalleryLayout.aspectRatio(width: $0.width, height: $0.height) },
            card: card
        )
        .onChange(of: items.map(\.id)) { _, ids in selection.retain(ids.contains) }
    }

    private func card(_ item: WallpaperItem, _ size: CGSize) -> some View {
        let isSelected = selection.selectedID == item.id
        return GalleryCard(
            size: size, isSelected: isSelected, enablesHoverZoom: gridZoom.enablesHoverZoom,
            onClick: { count in
                GallerySelection.handleClick(count, on: item.id, selection: $selection) { onDoubleClick(item) }
            },
            preview: {
                WallpaperThumbnail(url: imageURL(item))
                    .overlay {
                        if isPreviewLoading(item) {
                            ProgressView()
                                .controlSize(.large)
                                .padding(12)
                                .glassEffect(.regular, in: Circle())
                                .allowsHitTesting(false)
                                .accessibilityLabel("正在加载原图")
                        }
                    }
            },
            hoverContent: {
                WallpaperHoverActions(
                    isFavorite: item.isFavorite, isSetting: isDownloading(item), setTitle: setWallpaperTitle(item),
                    onToggleFavorite: { onToggleFavorite(item) }, onSet: { onSet(item, .both) }
                )
            }
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.title)，\(item.resolutionDescription)")
        .accessibilityHint("点击切换选中，双击查看原图")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { selection.toggle(item.id) }
        .accessibilityAction(named: "查看原图") { onDoubleClick(item) }
        .contextMenu {
            Button("查看原图") { onDoubleClick(item) }
            Button(setWallpaperTitle(item)) { onSet(item, .both) }
                .disabled(isDownloading(item))
            Button("仅设置桌面壁纸") { onSet(item, .desktop) }
                .disabled(isDownloading(item))
            Button(item.isFavorite ? "取消收藏" : "收藏") { onToggleFavorite(item) }
            if showsDelete {
                Divider()
                Button("删除", role: .destructive) { onDelete(item) }
            }
        }
    }

    private func setWallpaperTitle(_ item: WallpaperItem) -> String {
        let action = isApplied(item) ? "已同步壁纸" : "同步桌面与锁屏"
        return isDownloading(item) ? "正在设置…" : action
    }
}

private struct WallpaperThumbnail: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Color.clear.jarvisPanelBackground(cornerRadius: 0)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    // The row layout already derives the card width from the
                    // wallpaper's aspect ratio. Fit the bitmap inside that
                    // exact frame so the thumbnail never crops its edges.
                    .scaledToFit()
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .task(id: url, priority: .utility) {
            image = await WallpaperImageLoader.load(url: url)
        }
    }
}

struct WallpaperErrorState: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: JarvisSpacing.itemGap) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(Color.orange)
            Text(message)
                .font(JarvisTypography.secondary)
                .foregroundStyle(Color.jarvisTextSecondary)
                .multilineTextAlignment(.center)
            Button("重试", action: retry)
                .buttonStyle(JarvisSecondaryButtonStyle())
        }
        .frame(maxWidth: .infinity, minHeight: 250)
    }
}
