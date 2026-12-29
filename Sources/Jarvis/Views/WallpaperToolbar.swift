import SwiftUI

enum WallpaperCustomFilterPrompt {
    case randomSeed

    var title: String {
        switch self {
        case .randomSeed: "设置随机种子"
        }
    }

    var placeholder: String {
        switch self {
        case .randomSeed: "6 位英文字母或数字"
        }
    }

    var message: String {
        switch self {
        case .randomSeed: "使用相同种子可以重复获得相同的随机结果。"
        }
    }
}

struct WallpaperFilterToolbar: ToolbarContent {
    @ObservedObject var model: WallpaperViewModel
    let toolbarAlignment: HistoryToolbarAlignment
    @Binding var customFilterInput: String
    @Binding var customFilterPrompt: WallpaperCustomFilterPrompt?
    let applyOnlineFilters: () -> Void

    // MARK: - 工具栏

    /// 所有壁纸筛选器共用同一种工具栏下拉控件。
    @ToolbarContentBuilder
    private func filterItem(
        id: String,
        selection: JarvisDropdownOption,
        options: [JarvisDropdownOption],
        hint: (label: String, help: String),
        onSelect: @escaping (String) -> Void
    ) -> some ToolbarContent {
        let control = JarvisDropdownMenu(
            title: selection.title,
            options: options,
            selectionID: selection.id,
            accessibilityLabel: hint.label,
            help: hint.help,
            showsSelectedOption: false,
            onSelect: onSelect
        )
        .id(selection.id)

        if id == "wallpaper.filter.purity" {
            JarvisLeadingToolbarItem(id: id, alignment: toolbarAlignment) {
                control
            }
        } else {
            ToolbarItem(id: id, placement: .automatic) {
                control
            }
        }
    }

    @ToolbarContentBuilder
    var body: some ToolbarContent {
        wallhavenCoreFilters
        wallhavenAppearanceAndSortFilters
    }

    @ToolbarContentBuilder
    private var wallhavenCoreFilters: some ToolbarContent {
        purityFilterItem
        ToolbarSpacer(.fixed, placement: .automatic)
        resolutionFilterItem
        ToolbarSpacer(.fixed, placement: .automatic)
        ratioFilterItem
    }

    @ToolbarContentBuilder
    private var wallhavenAppearanceAndSortFilters: some ToolbarContent {
        ToolbarSpacer(.fixed, placement: .automatic)
        colorFilterItem
        ToolbarSpacer(.fixed, placement: .automatic)
        sortingFilterItem
        if model.selectedSorting == .toplist {
            ToolbarSpacer(.fixed, placement: .automatic)
            topRangeFilterItem
        }
        if model.selectedSorting == .random {
            ToolbarSpacer(.fixed, placement: .automatic)
            randomSeedFilterItem
        }
    }

    private var purityFilterItem: some ToolbarContent {
        filterItem(
            id: "wallpaper.filter.purity",
            selection: JarvisDropdownOption(id: model.selectedPurityPreset.rawValue, title: model.selectedPurityPreset.title),
            options: WallpaperPurityPreset.allCases.map {
                JarvisDropdownOption(id: $0.rawValue, title: $0.title)
            },
            hint: ("内容纯度", "NSFW 内容需要填写 Wallhaven API Key")
        ) { rawValue in
            guard let preset = WallpaperPurityPreset(rawValue: rawValue) else { return }
            model.selectedPurityPreset = preset
            applyOnlineFilters()
        }
    }

    private var resolutionFilterItem: some ToolbarContent {
        filterItem(
            id: "wallpaper.filter.resolution",
            selection: JarvisDropdownOption(id: model.selectedResolution.rawValue, title: model.selectedResolution.title),
            options: WallpaperResolution.galleryCases.map {
                JarvisDropdownOption(id: $0.rawValue, title: $0.title)
            },
            hint: ("分辨率筛选", "按最低分辨率筛选")
        ) { rawValue in
            guard let resolution = WallpaperResolution(rawValue: rawValue) else { return }
            model.selectedResolution = resolution
            applyOnlineFilters()
        }
    }

    private var ratioFilterItem: some ToolbarContent {
        filterItem(
            id: "wallpaper.filter.ratio",
            selection: JarvisDropdownOption(id: model.selectedRatio.rawValue, title: model.selectedRatio.title),
            options: WallpaperRatio.galleryCases.map {
                JarvisDropdownOption(id: $0.rawValue, title: $0.title)
            },
            hint: ("比例筛选", "按画面比例筛选")
        ) { rawValue in
            guard let ratio = WallpaperRatio(rawValue: rawValue) else { return }
            model.selectedRatio = ratio
            applyOnlineFilters()
        }
    }

    private var colorFilterItem: some ToolbarContent {
        filterItem(
            id: "wallpaper.filter.color",
            selection: JarvisDropdownOption(id: model.selectedColor?.rawValue ?? "none", title: model.selectedColor?.title ?? "不限颜色"),
            options: [JarvisDropdownOption(id: "none", title: "不限颜色")]
                + WallpaperColor.galleryCases.map {
                    JarvisDropdownOption(id: $0.rawValue, title: $0.title, colorHex: $0.rawValue)
                },
            hint: ("主色调", "按壁纸主色调筛选")
        ) { rawValue in
            model.selectedColor = WallpaperColor(rawValue: rawValue)
            applyOnlineFilters()
        }
    }

    private var sortingFilterItem: some ToolbarContent {
        filterItem(
            id: "wallpaper.filter.sorting",
            selection: JarvisDropdownOption(id: model.selectedSorting.rawValue, title: model.selectedSorting.title),
            options: WallpaperSorting.allCases.map {
                JarvisDropdownOption(id: $0.rawValue, title: $0.title)
            },
            hint: ("排序方式", "选择 Wallhaven 排序方式")
        ) { rawValue in
            guard let sorting = WallpaperSorting(rawValue: rawValue) else { return }
            model.selectedSorting = sorting
            applyOnlineFilters()
        }
    }

    private var topRangeFilterItem: some ToolbarContent {
        filterItem(
            id: "wallpaper.filter.top-range",
            selection: JarvisDropdownOption(id: model.selectedTopRange.rawValue, title: model.selectedTopRange.title),
            options: WallpaperTopRange.allCases.map {
                JarvisDropdownOption(id: $0.rawValue, title: $0.title)
            },
            hint: ("热门榜时间范围", "选择热门榜的统计时间范围")
        ) { rawValue in
            guard let range = WallpaperTopRange(rawValue: rawValue) else { return }
            model.selectedTopRange = range
            applyOnlineFilters()
        }
    }

    private var randomSeedFilterItem: some ToolbarContent {
        filterItem(
            id: "wallpaper.filter.random-seed",
            selection: JarvisDropdownOption(id: model.randomSeed.isEmpty ? "none" : model.randomSeed, title: model.randomSeed.isEmpty ? "随机种子" : "已设种子"),
            options: [
                JarvisDropdownOption(id: "none", title: "不指定种子"),
                JarvisDropdownOption(id: "editCustom", title: "设置种子…")
            ],
            hint: ("随机种子", "随机排序时，可设置种子以重复结果")
        ) { rawValue in
            if rawValue == "none" {
                model.randomSeed = ""
                applyOnlineFilters()
            } else if rawValue == "editCustom" {
                customFilterInput = model.randomSeed
                customFilterPrompt = .randomSeed
            }
        }
    }
}

/// 图库来源（在线图库 / 已下载 / 我的收藏）：与截图模块同一枚分组容器。
struct WallpaperLibraryToolbar: ToolbarContent {
    @Binding var libraryMode: WallpaperLibraryMode

    var body: some ToolbarContent {
        JarvisToolbarSurface(id: "wallpaper.library", placement: .primaryAction) {
            JarvisToolbarGroupedPicker(
                items: WallpaperLibraryMode.allCases,
                selection: $libraryMode,
                title: \.title
            )
        }
    }
}
