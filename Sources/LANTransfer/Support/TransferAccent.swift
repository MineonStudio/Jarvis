import AppKit
import Synchronization

/// A snapshot for the HTTP queue. Resolve AppKit's dynamic colors on the main thread.
public enum TransferAccent {
    private static let colors = Mutex("#0091FF,#0091FF")

    static var value: String {
        colors.withLock { $0 }
    }

    @MainActor public static func update(_ color: NSColor) {
        let pair = [NSAppearance.Name.aqua, .darkAqua].map { name in
            var result = "#0091FF"
            NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                if let rgb = color.usingColorSpace(.sRGB) {
                    result = "#" + [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map {
                        String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded()))
                    }.joined()
                }
            }
            return result
        }.joined(separator: ",")
        colors.withLock { $0 = pair }
    }
}
