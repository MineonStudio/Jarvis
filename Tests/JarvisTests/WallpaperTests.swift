import AppKit
@testable import Jarvis
import XCTest

final class WallpaperTests: XCTestCase {
    @MainActor
    func testDesktopWallpaperServiceUsesThePublicDesktopImageAPIForEachScreen() throws {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-public-wallpaper-test-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: imageURL) }
        try makeTestPNG().write(to: imageURL)

        var calls: [(URL, NSScreen, [NSWorkspace.DesktopImageOptionKey: Any])] = []
        let service = DesktopWallpaperService(
            screensProvider: { screens },
            setImage: { url, screen, options in
                calls.append((url, screen, options))
            }
        )

        try service.apply(imageURL: imageURL, target: .desktop)

        XCTAssertEqual(calls.count, screens.count)
        XCTAssertTrue(calls.allSatisfy { $0.0 == imageURL })
        XCTAssertTrue(
            calls.allSatisfy {
                ($0.2[.imageScaling] as? NSNumber)?.intValue ?? -1
                    == NSImageScaling.scaleProportionallyUpOrDown.rawValue
            }
        )
        XCTAssertTrue(calls.allSatisfy { ($0.2[.allowClipping] as? NSNumber)?.boolValue == true })
    }

    @MainActor
    func testWallpaperSystemServiceVerifiesSelectedImagesAndKeepsImmutableCopies() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Requires a display") }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-public-wallpaper-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("selected.png")
        let firstData = try makeTestPNG()
        try firstData.write(to: source)
        var selectedURL: URL?
        var calls: [URL] = []
        let service = WallpaperSystemService(
            desktopWallpaperService: DesktopWallpaperService(
                getImage: { _ in selectedURL },
                setImage: { url, _, _ in selectedURL = url; calls.append(url) }
            ),
            stableWallpaperDirectoryURL: root.appendingPathComponent("Stable")
        )
        try await service.apply(imageURL: source, target: .desktop)
        let firstURL = try XCTUnwrap(selectedURL)
        XCTAssertEqual(try Data(contentsOf: firstURL), firstData)
        let secondData = try makeTestPNG(red: true)
        try secondData.write(to: source)
        try await service.apply(imageURL: source, target: .desktop)
        let secondURL = try XCTUnwrap(selectedURL)
        XCTAssertNotEqual(firstURL, secondURL)
        XCTAssertEqual(try Data(contentsOf: firstURL), firstData)
        XCTAssertEqual(try Data(contentsOf: secondURL), secondData)
        try FileManager.default.removeItem(at: source)
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondURL.path))
        XCTAssertEqual(calls.count, NSScreen.screens.count * 2)
    }

    @MainActor
    func testWallpaperSystemServiceReportsUnconfirmedSystemImage() async throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Requires a display") }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-unconfirmed-wallpaper-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("selected.png")
        try makeTestPNG().write(to: source)
        let service = WallpaperSystemService(
            desktopWallpaperService: DesktopWallpaperService(
                getImage: { _ in URL(fileURLWithPath: "/System/default.heic") },
                setImage: { _, _, _ in }
            ),
            stableWallpaperDirectoryURL: root.appendingPathComponent("Stable")
        )
        do {
            try await service.apply(imageURL: source, target: .desktop)
            XCTFail("Must not report success when the system kept a different image")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("系统未确认"))
        }
    }

    @MainActor
    func testWallpaperSystemServiceRejectsLockScreenWithoutWritingFiles() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-unsupported-wallpaper-\(UUID().uuidString)")
        let service = WallpaperSystemService(stableWallpaperDirectoryURL: root)
        let source = root.appendingPathComponent("missing.png")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        do {
            try await service.apply(imageURL: source, target: .lockScreen)
            XCTFail("A separate lock screen is not supported")
        } catch {
            XCTAssertEqual(error as? DesktopWallpaperServiceError, .lockScreenUnavailable)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    /// Explicit opt-in: changes the real desktop and keeps durable image copies.
    /// Run with newline-separated local images selected for manual verification.
    @MainActor
    func testPublicWallpaperIntegration() async throws {
        guard let paths = ProcessInfo.processInfo.environment["JARVIS_WALLPAPER_INTEGRATION_IMAGES"] else {
            throw XCTSkip("Set JARVIS_WALLPAPER_INTEGRATION_IMAGES to verify the real desktop")
        }
        let service = WallpaperSystemService(
            stableWallpaperDirectoryURL: FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/Jarvis-Dev/SystemWallpaper")
        )
        for path in paths.split(separator: "\n") {
            let source = URL(fileURLWithPath: String(path))
            try await service.apply(imageURL: source, target: .desktop)
            try await Task.sleep(for: .seconds(2))
            for screen in NSScreen.screens {
                let actual = try XCTUnwrap(NSWorkspace.shared.desktopImageURL(for: screen))
                XCTAssertEqual(try Data(contentsOf: actual), try Data(contentsOf: source))
            }
        }
    }

    func makeTestPNG(red: Bool = false) throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let pixels = try XCTUnwrap(bitmap.bitmapData)
        for y in 0 ..< 2 {
            for x in 0 ..< 4 {
                let offset = y * bitmap.bytesPerRow + x * 4
                pixels[offset] = red ? 255 : 0
                pixels[offset + 1] = 0
                pixels[offset + 2] = red ? 0 : 255
                pixels[offset + 3] = 255
            }
        }
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }
}
