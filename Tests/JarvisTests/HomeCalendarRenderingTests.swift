import AppKit
@testable import Jarvis
import SwiftUI
import XCTest

@MainActor
final class HomeCalendarRenderingTests: XCTestCase {
    func testControlsStayInPlaceAcrossFiveAndSixWeekMonths() throws {
        for size in [CGSize(width: 280, height: 328), CGSize(width: 416, height: 520)] {
            let november = try render(11, at: size)
            let december = try render(12, at: size)
            // The compact layout starts drawing dates near y=100. Compare
            // only the two arrows and Today button, excluding the date cells.
            let controls = CGRect(x: size.width - 135, y: size.height == 328 ? 36 : 86, width: 120, height: 36)
            let first = try XCTUnwrap(november.cropping(to: controls))
            let second = try XCTUnwrap(december.cropping(to: controls))
            let before = try XCTUnwrap(NSBitmapImageRep(cgImage: first).representation(using: .png, properties: [:]))
            let after = try XCTUnwrap(NSBitmapImageRep(cgImage: second).representation(using: .png, properties: [:]))
            XCTAssertEqual(before, after, "Calendar controls moved at \(size)")
        }
    }

    private func render(_ month: Int, at size: CGSize) throws -> CGImage {
        let date = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: month, day: 15)))
        let renderer = ImageRenderer(content: HomeCalendarCard(month: date)
            .frame(width: size.width, height: size.height)
            .environment(\.locale, Locale(identifier: "zh_CN"))
            .environment(\.colorScheme, .light))
        renderer.scale = 1
        return try XCTUnwrap(renderer.cgImage)
    }
}
