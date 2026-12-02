import AppKit
import SwiftUI

struct ClassicNESPlayView: View {
    let engine: ClassicNESEngine
    let onClose: () -> Void
    @State private var failure: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
            if let failure {
                Text(failure)
                    .font(.title3)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(32)
            } else {
                ClassicNESScreen(engine: engine, onFailure: { failure = $0 }, onClose: onClose)
            }
            controls
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { engine.start() }
        .onDisappear { engine.stop() }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("键盘是 1P：方向键或 WASD，X / K 是 A，Z / J 是 B，回车或空格开始，Shift 选择")
            Text("手柄：第一只是 1P，第二只是 2P。十字键或左摇杆，下键 A，右键 B，菜单键开始，选择键或 L 选择")
        }
        .font(.caption2)
        .foregroundStyle(.white.opacity(0.86))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.black.opacity(0.55))
        .allowsHitTesting(false)
    }
}

private struct ClassicNESScreen: NSViewRepresentable {
    let engine: ClassicNESEngine
    let onFailure: (String) -> Void
    let onClose: () -> Void

    func makeNSView(context _: Context) -> ClassicNESScreenView {
        let view = ClassicNESScreenView()
        view.engine = engine
        view.onFailure = onFailure
        view.onClose = onClose
        return view
    }

    func updateNSView(_ nsView: ClassicNESScreenView, context _: Context) {
        nsView.engine = engine
        nsView.onFailure = onFailure
        nsView.onClose = onClose
    }

    static func dismantleNSView(_ nsView: ClassicNESScreenView, coordinator _: ()) {
        nsView.stop()
    }
}

final class ClassicNESScreenView: NSView {
    var engine: ClassicNESEngine?
    var onFailure: ((String) -> Void)?
    var onClose: (() -> Void)?
    private var timer: Timer?
    private var pressed = Set<UInt16>()
    private var image: NSImage?
    private var shownGeneration = 0
    private var reportedFailure = false

    override var acceptsFirstResponder: Bool {
        true
    }

    override var isOpaque: Bool {
        true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stop()
        } else {
            startTimer()
            window?.makeFirstResponder(self)
        }
    }

    override func mouseDown(with _: NSEvent) {
        window?.makeFirstResponder(self)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onClose?()
            return
        }
        pressed.insert(event.keyCode)
        publishKeys()
    }

    override func keyUp(with event: NSEvent) {
        pressed.remove(event.keyCode)
        publishKeys()
    }

    override func flagsChanged(with event: NSEvent) {
        if event.modifierFlags.contains(.shift) {
            pressed.insert(event.keyCode)
        } else {
            pressed.remove(56)
            pressed.remove(60)
        }
        publishKeys()
    }

    override func resignFirstResponder() -> Bool {
        pressed.removeAll()
        publishKeys()
        return true
    }

    override func draw(_: NSRect) {
        NSColor.black.setFill()
        bounds.fill()
        guard let image, image.size.width > 0, image.size.height > 0 else { return }
        let pixelAspect = (image.size.width * 8 / 7) / image.size.height
        let dest = aspectRect(pixelAspect)
        NSGraphicsContext.current?.imageInterpolation = .none
        image.draw(in: dest)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        pressed.removeAll()
        engine?.setKeyboard([])
    }

    @objc private func refreshTick() {
        if window?.isKeyWindow == true, window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }
        if !reportedFailure, let message = engine?.failureMessage() {
            reportedFailure = true
            onFailure?(message)
            return
        }
        guard let frame = engine?.copyFrame(), frame.generation != shownGeneration else { return }
        shownGeneration = frame.generation
        image = nsImage(from: frame)
        needsDisplay = true
    }

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, target: self, selector: #selector(refreshTick), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func publishKeys() {
        engine?.setKeyboard(ClassicNESKeyboard.buttons(keys: pressed))
    }

    private func aspectRect(_ pixelAspect: CGFloat) -> NSRect {
        guard bounds.width > 0, bounds.height > 0 else { return bounds }
        if bounds.width / bounds.height > pixelAspect {
            let width = bounds.height * pixelAspect
            return NSRect(x: (bounds.width - width) / 2, y: 0, width: width, height: bounds.height).integral
        }
        let height = bounds.width / pixelAspect
        return NSRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height).integral
    }

    private func nsImage(from frame: ClassicNESPresentedFrame) -> NSImage? {
        guard let cgImage = cgImage(from: frame) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    private func cgImage(from frame: ClassicNESPresentedFrame) -> CGImage? {
        guard let provider = CGDataProvider(data: frame.pixels as CFData) else { return nil }
        let alpha = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)
        return CGImage(
            width: frame.width,
            height: frame.height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: frame.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.union(alpha),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}
