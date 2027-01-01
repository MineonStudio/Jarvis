import AppKit

/// AX reports destinations, while WindowServer reports the rectangles currently
/// presented on screen. Only use complete rows so a missing window cannot shift IDs.
struct DesktopThumbnail: Equatable, Sendable {
    let id: CGWindowID
    let frame: CGRect

    static func rowsByDisplay(_ thumbnails: [Self], for spaces: [DesktopSpace]) -> [String: [CGRect]] {
        var result: [String: [CGRect]] = [:]
        for group in Dictionary(grouping: spaces, by: { $0.display.uuid }).values {
            guard let first = group.first else { continue }
            let screen = first.display.bounds
            let row = thumbnails.filter {
                let rect = $0.frame
                return rect.midX >= screen.minX && rect.midX < screen.maxX
                    && rect.minY >= screen.minY && rect.minY < screen.minY + rect.height / 2
            }.sorted { $0.frame.midX < $1.frame.midX }
            guard row.count == first.slotCount else { continue }
            // Keep fullscreen slots too, so labels can respect the neighboring thumbnails.
            result[first.display.uuid] = row.map(\.frame)
        }
        return result
    }

    static func read(ids: [CGWindowID], owner: pid_t) -> [Self] {
        let info: CFArray?
        if ids.isEmpty {
            info = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)
        } else {
            // CoreGraphics expects an array of raw window IDs, not NSNumbers.
            var pointers = ids.map { UnsafeRawPointer(bitPattern: UInt($0)) }
            let windows = CFArrayCreate(nil, &pointers, pointers.count, nil)
            info = CGWindowListCreateDescriptionFromArray(windows)
        }
        guard let windows = info as? [[String: Any]] else { return [] }
        return windows.compactMap { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t == owner,
                  window[kCGWindowLayer as String] as? Int == 15,
                  let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.width >= 66, frame.height >= 60, frame.height < 320
            else { return nil }
            return Self(id: id, frame: frame)
        }
    }
}

/// AX reports the expanded layout before the thumbnails reach it. Compare
/// sparse samples of the actual windows instead of animating labels every frame.
struct DesktopLabelReadiness {
    private var previous: [CGWindowID: CGRect]?

    mutating func isStable(_ thumbnails: [DesktopThumbnail], rows: [DesktopSpaceRow]) -> Bool {
        var frames: [CGWindowID: CGRect] = [:]
        for thumbnail in thumbnails {
            guard frames.updateValue(thumbnail.frame, forKey: thumbnail.id) == nil else {
                previous = nil
                return false
            }
        }
        defer { previous = frames }
        guard !rows.isEmpty, previous == frames else { return false }
        // Older systems only expose the AX geometry.
        if frames.isEmpty {
            return true
        }
        return rows.allSatisfy { row in
            let settled = frames.values.filter { frame in
                row.bar.contains(CGPoint(x: frame.midX, y: frame.midY))
                    && abs(row.bar.maxY - frame.maxY) <= 8
            }
            return settled.count == row.items.count
        }
    }
}
