import AppKit
import SwiftUI

enum GamePlazaCategory: String, CaseIterable, Identifiable {
    case all = "全部"
    case action = "动作"
    case shooting = "射击"
    case fighting = "格斗"
    case sports = "体育"
    case rolePlaying = "角色扮演"
    case strategy = "策略"
    case puzzle = "益智"

    var id: String {
        rawValue
    }
}

struct GamePlazaGallery: View {
    let category: GamePlazaCategory
    let gridZoom: HistoryGridZoomLevel
    let onStart: (ClassicNESGame) -> Void
    @State private var selection = GallerySelection<ClassicNESGame.ID>()

    private static let classicGames = ClassicNESCatalog.load()

    private var visibleGames: [ClassicNESGame] {
        Self.classicGames.filter(shows)
    }

    private func shows(_ game: ClassicNESGame) -> Bool {
        category == .all || game.genre.rawValue == category.rawValue
    }

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                FixedRatioGallery(
                    items: visibleGames, availableWidth: viewport.size.width,
                    targetWidth: gridZoom.cardWidth,
                    card: card
                )
                .padding(.bottom, HistoryGridMetrics.historyPanelInset)
                .galleryBackground(minHeight: viewport.size.height) { selection.clear() }
            }
            .scrollIndicators(.hidden)
        }
        .onChange(of: visibleGames.map(\.id)) { _, ids in selection.retain(ids.contains) }
    }

    private func card(_ game: ClassicNESGame, _ size: CGSize) -> some View {
        let isSelected = selection.selectedID == game.id
        return GalleryCard(
            size: size, isSelected: isSelected, enablesHoverZoom: gridZoom.enablesHoverZoom,
            onClick: { count in
                GallerySelection.handleClick(count, on: game.id, selection: $selection) { onStart(game) }
            },
            preview: { ClassicNESPoster(game: game) },
            leading: { Label(game.genre.rawValue, systemImage: icon(game.genre)) },
            trailing: { Text(game.name) }
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(game.name)
        .accessibilityHint(hint(game))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { selection.toggle(game.id) }
        .accessibilityAction(named: "开始游戏") { onStart(game) }
        .contextMenu {
            Button("开始游戏", systemImage: "play.fill") { onStart(game) }
        }
    }

    private func icon(_ genre: ClassicNESGenre) -> String {
        switch genre {
        case .action: "figure.run"
        case .shooting: "scope"
        case .fighting: "figure.boxing"
        case .sports: "sportscourt"
        case .rolePlaying: "book.closed"
        case .strategy: "checkerboard.rectangle"
        case .puzzle: "puzzlepiece"
        }
    }

    private func hint(_ game: ClassicNESGame) -> String {
        let maker = game.publisher.map { "\($0)。" } ?? ""
        let players = game.players == 2 ? "可以两人同屏玩。" : "单人游戏。"
        return "\(maker)\(players)点击切换选中，双击开始"
    }
}

private struct ClassicNESPoster: View {
    let game: ClassicNESGame

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottomLeading) {
                backdrop(in: geometry.size)
                LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .center, endPoint: .bottom)
                Text(game.name)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.55)
                    .shadow(color: .black.opacity(0.55), radius: 2, y: 1)
                    .padding(16)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func backdrop(in size: CGSize) -> some View {
        if let cover = ClassicNESCoverCache.image(for: game) {
            Image(nsImage: cover)
                .interpolation(.none)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped()
        } else {
            LinearGradient(colors: [accent, base], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private var hue: Double {
        var hash = 0
        for byte in game.id.utf8 {
            hash = (hash &* 31 &+ Int(byte)) & 0x7FFF_FFFF
        }
        return Double(hash % 360) / 360
    }

    private var base: Color {
        Color(hue: hue, saturation: 0.46, brightness: 0.24)
    }

    private var accent: Color {
        Color(hue: hue, saturation: 0.55, brightness: 0.58)
    }
}

@MainActor
private enum ClassicNESCoverCache {
    private static var images: [String: NSImage] = [:]

    static func image(for game: ClassicNESGame) -> NSImage? {
        if let cached = images[game.id] {
            return cached
        }
        guard let url = ClassicNESLibrary.coverURL(for: game),
              let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = false
        images[game.id] = image
        return image
    }
}
