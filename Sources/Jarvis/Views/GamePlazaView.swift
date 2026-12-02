import SwiftUI

struct GamePlazaView: View {
    @State private var selectedCategory: GamePlazaCategory = .all
    @State private var gridZoom: HistoryGridZoomLevel = .regular

    var body: some View {
        JarvisContentArea(
            bottomContentPadding: 0,
            leadingToolbar: {
                JarvisLeadingToolbarSurface(id: "games.category") {
                    JarvisToolbarGroupedPicker(
                        items: GamePlazaCategory.allCases,
                        selection: $selectedCategory,
                        title: \.rawValue
                    )
                }
            },
            trailingToolbar: {
                ToolbarItem(id: "games.grid-zoom", placement: .automatic) {
                    HistoryGridZoomControl(selection: $gridZoom)
                }
            },
            content: { plazaGallery }
        )
    }

    private var plazaGallery: some View {
        GamePlazaGallery(
            category: selectedCategory,
            gridZoom: gridZoom,
            onStart: { ClassicNESWindowController.shared.show(game: $0) }
        )
    }
}
