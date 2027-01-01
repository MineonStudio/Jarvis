import AppKit

struct MenuBarNetworkSpeed: Equatable, Sendable {
    let upload: String
    let download: String

    init(_ rates: NetworkRates) {
        upload = Self.format(rates.upload)
        download = Self.format(rates.download)
    }

    private static func format(_ bytesPerSecond: Double) -> String {
        let kbps = bytesPerSecond * 8 / 1000
        switch kbps {
        case ..<999.95: return String(format: "%.1f Kbps", kbps)
        case ..<999_950: return String(format: "%.1f Mbps", kbps / 1000)
        default: return String(format: "%.1f Gbps", kbps / 1_000_000)
        }
    }

    /// Keep neighboring status items stationary as rates and units change.
    static let width: CGFloat = 73

    func draw(in rect: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold),
            .foregroundColor: NSColor.black
        ]
        for (index, line) in ["\(upload) ↑", "\(download) ↓"].enumerated() {
            let size = line.size(withAttributes: attributes)
            let center = rect.midY + (index == 0 ? -5 : 5)
            line.draw(
                at: NSPoint(x: rect.maxX - ceil(size.width), y: (center - size.height / 2).rounded()),
                withAttributes: attributes
            )
        }
    }
}
