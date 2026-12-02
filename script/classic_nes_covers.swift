import AppKit
import Foundation
import JarvisNESHost

/// One title frame per installed ROM. The picture with the most color wins,
/// so a blank boot screen loses to the logo or the attract mode.
@main
enum ClassicNESCoverTool {
    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count == 3 else {
            fputs("usage: classic_nes_covers <roms> <covers>\n", stderr)
            exit(2)
        }
        let roms = URL(fileURLWithPath: arguments[1], isDirectory: true)
        let covers = URL(fileURLWithPath: arguments[2], isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: covers, withIntermediateDirectories: true)
            let files = try FileManager.default.contentsOfDirectory(at: roms, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "nes" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            var written = 0
            for rom in files {
                let name = rom.deletingPathExtension().lastPathComponent + ".png"
                guard let png = capture(rom) else {
                    fputs("skip \(rom.lastPathComponent)\n", stderr)
                    continue
                }
                try png.write(to: covers.appendingPathComponent(name))
                written += 1
                print(name)
            }
            print("\(written) covers -> \(covers.path)")
        } catch {
            fputs("\(error)\n", stderr)
            exit(1)
        }
    }

    private static func capture(_ rom: URL) -> Data? {
        // Stay on the attract mode. A held Start skips the title into play.
        guard load(rom, saveDirectory: NSTemporaryDirectory()) else { return nil }
        defer { jarvis_nes_unload() }
        var scenes: [(frame: Frame, hold: Int, at: Int)] = []
        for index in 1 ... 720 {
            jarvis_nes_run_frame()
            guard index.isMultiple(of: 12), let shot = Frame.current(), shot.score >= 2 else { continue }
            if let last = scenes.indices.last, scenes[last].frame.similar(to: shot) {
                scenes[last].hold += 1
                if shot.score > scenes[last].frame.score {
                    scenes[last].frame = shot
                    scenes[last].at = index
                }
            } else {
                scenes.append((shot, 1, index))
            }
        }
        let held = scenes.filter { $0.hold >= 3 }
        let pool = held.isEmpty ? scenes : held
        let pictured = pool.filter { $0.frame.brightness < 0.86 }
        let candidates = pictured.isEmpty ? pool : pictured
        // Publisher splashes come first. Prefer a picture from after that.
        let afterSplash = candidates.filter { $0.at >= 180 }
        let ranked = afterSplash.isEmpty ? candidates : afterSplash
        let choice = ranked.max { lhs, rhs in
            if lhs.frame.score != rhs.frame.score {
                return lhs.frame.score < rhs.frame.score
            }
            return lhs.hold < rhs.hold
        }
        return choice?.frame.png()
    }

    private static func load(_ rom: URL, saveDirectory: String) -> Bool {
        rom.path.withCString { path in
            saveDirectory.withCString { directory in
                jarvis_nes_load(path, directory) == 0
            }
        }
    }
}

private struct Frame {
    let pixels: Data
    let width: Int
    let height: Int
    let score: Int
    let brightness: Double
    let signature: [UInt8]

    static func current() -> Frame? {
        var width: Int32 = 0
        var height: Int32 = 0
        guard let pointer = jarvis_nes_framebuffer(&width, &height), width > 0, height > 0 else { return nil }
        let count = Int(width) * Int(height) * 4
        let pixels = Data(bytes: pointer, count: count)
        let signature = thumbnail(pixels, Int(width), Int(height))
        let brightness = Double(signature.reduce(0) { $0 + Int($1) }) / Double(max(signature.count, 1)) / 255
        return Frame(
            pixels: pixels,
            width: Int(width),
            height: Int(height),
            score: diversity(pixels, Int(width), Int(height)),
            brightness: brightness,
            signature: signature
        )
    }

    func similar(to other: Frame) -> Bool {
        let count = min(signature.count, other.signature.count)
        guard count > 0 else { return false }
        var delta = 0
        for index in 0 ..< count {
            delta += abs(Int(signature[index]) - Int(other.signature[index]))
        }
        return delta / count < 14
    }

    func png() -> Data? {
        pixels.withUnsafeBytes { raw -> Data? in
            guard let base = raw.baseAddress else { return nil }
            let provider = CGDataProvider(dataInfo: nil, data: base, size: pixels.count) { _, _, _ in }
            guard let provider else { return nil }
            let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
            guard let image = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: bitmap),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            ) else { return nil }
            let rep = NSBitmapImageRep(cgImage: image)
            return rep.representation(using: .png, properties: [:])
        }
    }
}

private func thumbnail(_ pixels: Data, _ width: Int, _ height: Int) -> [UInt8] {
    var bytes = [UInt8]()
    bytes.reserveCapacity(8 * 8)
    pixels.withUnsafeBytes { raw in
        let words = raw.bindMemory(to: UInt32.self)
        for row in 0 ..< 8 {
            for column in 0 ..< 8 {
                let x = min(width - 1, column * width / 8 + width / 16)
                let y = min(height - 1, row * height / 8 + height / 16)
                let word = words[y * width + x]
                let red = Int((word >> 16) & 0xFF)
                let green = Int((word >> 8) & 0xFF)
                let blue = Int(word & 0xFF)
                bytes.append(UInt8((red * 3 + green * 6 + blue) / 10))
            }
        }
    }
    return bytes
}

private func diversity(_ pixels: Data, _ width: Int, _ height: Int) -> Int {
    var colors = Set<UInt32>()
    pixels.withUnsafeBytes { raw in
        let words = raw.bindMemory(to: UInt32.self)
        let step = 8
        var index = 0
        while index < width * height {
            let word = words[index]
            let red = (word >> 16) & 0xFF
            let green = (word >> 8) & 0xFF
            let blue = word & 0xFF
            if red + green + blue > 24 {
                colors.insert((red & 0xF0) << 8 | (green & 0xF0) << 4 | (blue & 0xF0))
            }
            index += step
        }
    }
    return colors.count
}
