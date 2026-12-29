import Foundation

extension WallpaperItem {
    func matchesLibraryQuery(_ query: String) -> Bool {
        let metadata = [title, authorName ?? "", sourceID, fileExtension, "\(width)x\(height)"].joined(separator: " ")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { metadata.localizedStandardContains(String($0)) }
    }
}
