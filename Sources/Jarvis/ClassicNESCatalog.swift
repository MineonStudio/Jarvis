import Foundation

enum ClassicNESGenre: String, Codable, CaseIterable, Sendable {
    case action = "动作"
    case shooting = "射击"
    case fighting = "格斗"
    case sports = "体育"
    case rolePlaying = "角色扮演"
    case strategy = "策略"
    case puzzle = "益智"
}

struct ClassicNESGame: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let publisher: String?
    let fileName: String
    let cover: String?
    /// 2 means two people can play at once. Anything else is a one-player game.
    let players: Int
    let genre: ClassicNESGenre

    init(
        id: String,
        name: String,
        publisher: String?,
        fileName: String,
        cover: String? = nil,
        players: Int = 1,
        genre: ClassicNESGenre = .action
    ) {
        self.id = id
        self.name = name
        self.publisher = publisher
        self.fileName = fileName
        self.cover = cover
        self.players = players
        self.genre = genre
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case publisher
        case fileName = "nes_file"
        case cover
        case players
        case genre
    }
}

enum ClassicNESCatalog {
    static func load(bundle: Bundle = .main) -> [ClassicNESGame] {
        guard let url = bundle.url(
            forResource: "index-zh-cn",
            withExtension: "json",
            subdirectory: "ClassicNES"
        ), let data = try? Data(contentsOf: url) else { return [] }
        return (try? games(from: data)) ?? []
    }

    static func games(from data: Data) throws -> [ClassicNESGame] {
        try JSONDecoder().decode([ClassicNESGame].self, from: data)
    }
}

enum ClassicNESLibrary {
    static func romURL(
        for game: ClassicNESGame,
        bundle: Bundle = .main,
        supportDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) -> URL? {
        let name = "\(game.id).nes"
        if let bundled = bundle.resourceURL?.appendingPathComponent("ClassicNES/roms/\(name)"),
           fileManager.fileExists(atPath: bundled.path)
        {
            return bundled
        }
        let stored = (supportDirectory ?? JarvisAppDirectory.url("ClassicNES/roms")).appendingPathComponent(name)
        guard fileManager.fileExists(atPath: stored.path) else { return nil }
        return stored
    }

    static func saveURL(for game: ClassicNESGame) -> URL {
        JarvisAppDirectory.url("ClassicNES/saves").appendingPathComponent("\(game.id).sav")
    }

    /// Cover art stays next to the ROMs: the bundle copy first, then this machine's library.
    static func coverURL(
        for game: ClassicNESGame,
        bundle: Bundle = .main,
        supportDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) -> URL? {
        let name = coverFileName(for: game)
        if let bundled = bundle.resourceURL?.appendingPathComponent("ClassicNES/covers/\(name)"),
           fileManager.fileExists(atPath: bundled.path)
        {
            return bundled
        }
        let stored = (supportDirectory ?? JarvisAppDirectory.url("ClassicNES/covers")).appendingPathComponent(name)
        guard fileManager.fileExists(atPath: stored.path) else { return nil }
        return stored
    }

    /// The index names each picture. A path outside the cover folder is ignored.
    static func coverFileName(for game: ClassicNESGame) -> String {
        let fallback = "\(game.id).png"
        guard let raw = game.cover else { return fallback }
        let name = (raw as NSString).lastPathComponent
        guard name == raw, name.hasSuffix(".png"), !name.hasPrefix(".") else { return fallback }
        return name
    }
}
