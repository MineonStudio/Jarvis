@testable import Jarvis
import XCTest

final class WallpaperSearchTests: XCTestCase {
    func testLocalSearchMatchesMultipleTermsAcrossFields() {
        let url = URL(fileURLWithPath: "/tmp/sample.jpg")
        let item = WallpaperItem(
            id: "sample", source: .local, sourceID: "sample", title: "山间日出",
            previewURL: url, originalURL: url, sourcePageURL: nil,
            authorName: "Studio", authorURL: nil, width: 1920, height: 1080,
            fileExtension: "jpg", licenseName: nil, licenseURL: nil, isFavorite: true
        )
        XCTAssertTrue(item.matchesLibraryQuery("日出 studio 1920x1080"))
        XCTAssertTrue(item.matchesLibraryQuery("  "))
        XCTAssertFalse(item.matchesLibraryQuery("日出 2560"))
    }
}
