@testable import Jarvis
import XCTest

final class ClassicNESTests: XCTestCase {
    func testClassicCategoryJoinsThePlaza() {
        XCTAssertEqual(GamePlazaCategory.allCases.map(\.rawValue), [
            "全部", "动作", "射击", "格斗", "体育", "角色扮演", "策略", "益智"
        ])
        XCTAssertEqual(
            ClassicNESGenre.allCases.map(\.rawValue),
            Array(GamePlazaCategory.allCases.dropFirst().map(\.rawValue))
        )
    }

    func testCatalogListsTheChinesePack() throws {
        let games = try ClassicNESCatalog.games(from: catalogData())
        XCTAssertEqual(games.count, 185)
        XCTAssertEqual(Set(games.map(\.id)).count, 185)
        XCTAssertEqual(games[0].id, "0-0")
        XCTAssertEqual(games[0].name, "热血格斗")
        XCTAssertEqual(games[0].cover, "0-0.png")
        XCTAssertEqual(games[0].players, 2)
        XCTAssertEqual(games[0].genre, .fighting)
        XCTAssertEqual(games.first { $0.id == "9-0" }?.players, 1)
        XCTAssertEqual(games.first { $0.id == "9-0" }?.genre, .action)
        XCTAssertEqual(games.filter { $0.players == 2 }.map(\.name), [
            "热血格斗", "热血足球", "热血新纪录", "热血篮球", "热血物语", "热血躲避球", "热血时代剧", "热血曲棍球",
            "双截龙Ⅱ", "双截龙Ⅲ", "超级魂斗罗", "空中魂斗罗", "魂斗罗力量", "忍者神龟Ⅱ",
            "松鼠大作战", "松鼠大作战Ⅱ", "炸弹人", "泡泡龙", "绿色兵团", "古巴战士", "玛丽医生",
            "赤影战士", "筋肉人", "一揆", "战斧"
        ])
        XCTAssertEqual(games.first { $0.id == "32" }?.name, "虎门销烟")
        XCTAssertEqual(games.first { $0.id == "32" }?.publisher, "酷哥电子")
        XCTAssertEqual(games.first { $0.id == "32" }?.genre, .rolePlaying)
        XCTAssertEqual(names(games, .action).count, 60)
        XCTAssertEqual(names(games, .shooting), [
            "超级魂斗罗", "空中魂斗罗", "魂斗罗力量", "三只小猪", "杀戮战场", "超越地平线", "烈火92",
            "古巴战士", "1942", "1944", "荒野大镖客", "中东战争", "霹雳神兵", "双鹰•乔兄弟的复仇",
            "中华大仙", "合金风暴", "异形之太空探险者", "打鸭子"
        ])
        XCTAssertEqual(names(games, .fighting), [
            "热血格斗", "筋肉人", "幽游白书Final•魔界最强列传", "龙珠Z•超武斗传2", "拳皇R2"
        ])
        XCTAssertEqual(names(games, .sports), [
            "热血足球", "热血新纪录", "热血篮球", "热血躲避球", "热血曲棍球", "月宫桌球", "康体舞王", "甲A"
        ])
        XCTAssertEqual(names(games, .strategy), [
            "围棋大战", "中国象棋", "棋王", "圣火列传", "魔法门•英雄无敌", "欧陆之战", "争霸世纪",
            "三国志英杰传", "杨家将", "战国群雄传", "乱世三国"
        ])
        XCTAssertEqual(names(games, .puzzle), [
            "摩艾君", "我想尿尿", "玛丽医生", "疯狂鸡蛋仔", "游戏宝贝", "换装人", "金曲KTV"
        ])
        XCTAssertEqual(names(games, .rolePlaying).count, 76)
        XCTAssertEqual(games.first { $0.id == "w-1-0" }?.genre, .rolePlaying)
        XCTAssertEqual(Array(names(games, .action).prefix(4)), ["热血物语", "热血时代剧", "双截龙Ⅱ", "双截龙Ⅲ"])
    }

    private func names(_ games: [ClassicNESGame], _ genre: ClassicNESGenre) -> [String] {
        games.filter { $0.genre == genre }.map(\.name)
    }

    func testKeyboardCoversPadAndLetters() {
        let buttons = ClassicNESKeyboard.buttons(keys: [126, 13, 125, 123, 124, 7, 6, 36, 60])
        XCTAssertEqual(
            buttons,
            [.up, .down, .left, .right, .a, .b, .start, .select]
        )
        XCTAssertEqual(ClassicNESKeyboard.buttons(keys: [40]), .a)
        XCTAssertEqual(ClassicNESKeyboard.buttons(keys: [38]), .b)
        XCTAssertEqual(ClassicNESKeyboard.buttons(keys: [49, 48]), [.start, .select])
    }

    func testGamepadMapsSouthToAAndStickToDirections() {
        var pad = ClassicNESPadSnapshot()
        pad.south = true
        pad.east = true
        pad.north = true
        pad.west = true
        pad.menu = true
        pad.leftShoulder = true
        pad.stickX = -0.8
        pad.stickY = 0.8
        XCTAssertEqual(
            ClassicNESGamepad.buttons(pad: pad),
            [.a, .b, .turboA, .turboB, .start, .select, .left, .up]
        )
        pad.stickX = 0.2
        pad.stickY = -0.2
        pad.down = true
        XCTAssertTrue(ClassicNESGamepad.buttons(pad: pad).contains(.down))
        XCTAssertFalse(ClassicNESGamepad.buttons(pad: pad).contains(.left))
    }

    func testTwoGamepadsStayOnSeparatePorts() {
        let players = ClassicNESGamepad.buttonsByPlayer(controllers: [
            ClassicNESControllerState(playerSlot: nil, pad: pad(south: true)),
            ClassicNESControllerState(playerSlot: nil, pad: pad(east: true, left: true))
        ])
        XCTAssertEqual(players, [[.a], [.b, .left]])
    }

    func testPlayerSlotKeepsTheSecondControllerOnPortTwo() {
        let players = ClassicNESGamepad.buttonsByPlayer(controllers: [
            ClassicNESControllerState(playerSlot: 1, pad: pad(south: true)),
            ClassicNESControllerState(playerSlot: 0, pad: pad(east: true))
        ])
        XCTAssertEqual(players, [[.b], [.a]])
    }

    func testAThirdGamepadDoesNotReplaceEitherPlayer() {
        let players = ClassicNESGamepad.buttonsByPlayer(controllers: [
            ClassicNESControllerState(playerSlot: nil, pad: pad(south: true)),
            ClassicNESControllerState(playerSlot: nil, pad: pad(east: true)),
            ClassicNESControllerState(playerSlot: nil, pad: pad(menu: true))
        ])
        XCTAssertEqual(players, [[.a], [.b]])
    }

    func testLibraryReadsAnInstalledROM() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let game = ClassicNESGame(id: "sample", name: "示例", publisher: nil, fileName: "示例.nes")
        let rom = directory.appendingPathComponent("sample.nes")
        try Data([0x4E, 0x45, 0x53, 0x1A]).write(to: rom)
        let found = ClassicNESLibrary.romURL(
            for: game, bundle: Bundle(for: ClassicNESTests.self), supportDirectory: directory
        )
        XCTAssertEqual(found?.path, rom.path)
        XCTAssertNil(ClassicNESLibrary.romURL(
            for: ClassicNESGame(id: "missing", name: "没有", publisher: nil, fileName: "没有.nes"),
            bundle: Bundle(for: ClassicNESTests.self),
            supportDirectory: directory
        ))
        let cover = directory.appendingPathComponent("sample.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: cover)
        let pictured = ClassicNESGame(id: "sample", name: "示例", publisher: nil, fileName: "示例.nes", cover: "sample.png")
        XCTAssertEqual(
            ClassicNESLibrary.coverURL(for: pictured, bundle: Bundle(for: ClassicNESTests.self), supportDirectory: directory)?.path,
            cover.path
        )
        let escaped = ClassicNESGame(
            id: "other", name: "示例", publisher: nil, fileName: "示例.nes", cover: "../sample.png"
        )
        XCTAssertEqual(ClassicNESLibrary.coverFileName(for: escaped), "other.png")
        XCTAssertNil(ClassicNESLibrary.coverURL(
            for: escaped, bundle: Bundle(for: ClassicNESTests.self), supportDirectory: directory
        ))
    }

    func testSyntheticROMProducesAFrame() throws {
        let rom = try writeSyntheticROM()
        defer {
            ClassicNESCore.unload()
            try? FileManager.default.removeItem(at: rom)
        }
        XCTAssertEqual(ClassicNESCore.load(path: rom.path, saveDirectory: NSTemporaryDirectory()), 0)
        ClassicNESCore.setButtons(.start)
        ClassicNESCore.runFrame()
        let frame = try XCTUnwrap(ClassicNESCore.framebuffer())
        XCTAssertEqual(frame.width, 256)
        XCTAssertEqual(frame.height, 240)
        XCTAssertEqual(frame.pixels.count, 256 * 240 * 4)
        ClassicNESCore.withAudio { _, frames in
            XCTAssertGreaterThan(frames, 0)
        }
    }

    func testInstalledGamesLeaveTheTitlePattern() throws {
        let support = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Jarvis-Dev/ClassicNES/roms")
        guard FileManager.default.fileExists(atPath: support.path) else { return }
        let games = try ClassicNESCatalog.games(from: catalogData())
        for id in ["7-0", "0-1", "0-0", "n-0", "n-29"] {
            let game = try XCTUnwrap(games.first { $0.id == id })
            let rom = try XCTUnwrap(ClassicNESLibrary.romURL(
                for: game, bundle: Bundle(for: ClassicNESTests.self), supportDirectory: support
            ))
            defer { ClassicNESCore.unload() }
            XCTAssertEqual(ClassicNESCore.load(path: rom.path, saveDirectory: NSTemporaryDirectory()), 0, game.name)
            ClassicNESCore.setButtons([])
            for _ in 0 ..< 300 {
                ClassicNESCore.runFrame()
            }
            let frame = try XCTUnwrap(ClassicNESCore.framebuffer(), game.name)
            XCTAssertEqual(frame.width, 256, game.name)
            XCTAssertGreaterThan(frame.height, 200, game.name)
            XCTAssertGreaterThan(colorCount(frame.pixels), 1, game.name)
        }
    }

    private func pad(
        south: Bool = false,
        east: Bool = false,
        left: Bool = false,
        menu: Bool = false
    ) -> ClassicNESPadSnapshot {
        var pad = ClassicNESPadSnapshot()
        pad.south = south
        pad.east = east
        pad.left = left
        pad.menu = menu
        return pad
    }

    private func catalogData() throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/ClassicNES/index-zh-cn.json")
        return try Data(contentsOf: url)
    }

    private func writeSyntheticROM() throws -> URL {
        var rom = Data(repeating: 0, count: 16 + 16384 + 8192)
        rom.replaceSubrange(0 ..< 4, with: Data([0x4E, 0x45, 0x53, 0x1A]))
        rom[4] = 1
        rom[5] = 1
        let program = 16
        rom[program] = 0x4C
        rom[program + 1] = 0x00
        rom[program + 2] = 0x80
        let vectors = program + 0x3FFA
        for slot in 0 ..< 3 {
            rom[vectors + slot * 2] = 0x00
            rom[vectors + slot * 2 + 1] = 0x80
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).nes")
        try rom.write(to: url)
        return url
    }

    private func colorCount(_ pixels: Data) -> Int {
        var colors = Set<UInt32>()
        pixels.withUnsafeBytes { raw in
            let words = raw.bindMemory(to: UInt32.self)
            let step = max(1, words.count / 400)
            var index = 0
            while index < words.count {
                colors.insert(words[index])
                index += step
            }
        }
        return colors.count
    }
}
