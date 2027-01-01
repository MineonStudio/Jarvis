import AppKit
import Combine

enum PinnedScreenshotZoom {
    static let step: CGFloat = 0.1
    static let minimum: CGFloat = 0.2
    static let maximum: CGFloat = 4

    static func scrollDelta(
        scrollingDeltaY: CGFloat,
        isWindowKey: Bool
    ) -> CGFloat? {
        guard isWindowKey, abs(scrollingDeltaY) > 0.01 else { return nil }
        return scrollingDeltaY > 0 ? step : -step
    }

    static func adjustedZoom(
        from current: CGFloat,
        scrollingDeltaY: CGFloat,
        isWindowKey: Bool
    ) -> CGFloat? {
        guard let delta = scrollDelta(
            scrollingDeltaY: scrollingDeltaY,
            isWindowKey: isWindowKey
        ) else {
            return nil
        }
        let stepped = (current / step).rounded() * step + delta
        return min(max(stepped, minimum), maximum)
    }
}

final class PinnedScreenshotWindow: NSPanel, NSWindowDelegate {
    var onEscape: (() -> Void)?
    var onDidResignKey: (() -> Void)?
    var onScrollZoom: ((CGFloat) -> Void)?

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        false
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == JarvisKeyCode.escape {
            onEscape?()
            return
        }
        if event.type == .scrollWheel {
            guard let delta = PinnedScreenshotZoom.scrollDelta(
                scrollingDeltaY: event.scrollingDeltaY,
                isWindowKey: isKeyWindow
            ) else {
                super.sendEvent(event)
                return
            }
            onScrollZoom?(delta)
            return
        }
        super.sendEvent(event)
    }

    func windowDidResignKey(_: Notification) {
        onDidResignKey?()
    }
}

final class PinnedScreenshotContainerView: NSView {
    private let imageSize: CGSize
    private let contentInset: CGFloat
    private let editor: ScreenshotEditorModel
    private let onActivate: (() -> Void)?
    /// 右键菜单里的「编辑」（由控制器接到编辑流程上）。
    var onEdit: (() -> Void)?
    /// 「编辑」当前能不能开：同时只允许一场编辑，会话进行中这一项置灰。
    var canEdit: (() -> Bool)?
    /// 右键菜单里的「销毁」（由控制器接到销毁流程上）。
    var onDestroy: (() -> Void)?
    /// 右键「复制图片」写入剪贴板之后。
    var onCopied: (() -> Void)?
    var isSelected = false {
        didSet {
            needsDisplay = true
        }
    }

    /// 贴图周围那圈光晕。右键菜单里能关掉，`PinnedScreenshotItem` 换图时会
    /// 把它带过去，所以别在这里写死。
    var showsShadow = true {
        didSet { needsDisplay = true }
    }

    private var initialWindowOrigin: NSPoint?
    private var initialMouseLocation: NSPoint?
    private(set) var zoom: CGFloat = 1

    init(
        frame frameRect: NSRect,
        imageSize: CGSize,
        contentInset: CGFloat,
        editor: ScreenshotEditorModel,
        onActivate: (() -> Void)?
    ) {
        self.imageSize = imageSize
        self.contentInset = contentInset
        self.editor = editor
        self.onActivate = onActivate
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        updateShadowAppearance()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// A pin can float above an inactive app. Accept the first click so the
    /// entire pin activates immediately instead of requiring a second click.
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }

    /// 复制、编辑、找到存到哪儿去都没有入口。
    override func menu(for _: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let copyItem = NSMenuItem(
            title: "复制图片",
            action: #selector(copyImageToPasteboard),
            keyEquivalent: ""
        )
        copyItem.target = self
        menu.addItem(copyItem)

        let editItem = NSMenuItem(title: "编辑", action: #selector(editPin), keyEquivalent: "")
        editItem.target = self
        editItem.isEnabled = canEdit?() ?? true
        menu.addItem(editItem)

        // 标题报的是**点下去会做什么**：现在有光晕就写「隐藏阴影」。
        // 当前状态用不着写在标题里——光晕本身就看得见。
        let shadowItem = NSMenuItem(
            title: showsShadow ? "隐藏阴影" : "显示阴影",
            action: #selector(toggleShadow),
            keyEquivalent: ""
        )
        shadowItem.target = self
        menu.addItem(shadowItem)

        menu.addItem(.separator())
        let destroyItem = NSMenuItem(title: "销毁", action: #selector(destroyPin), keyEquivalent: "")
        destroyItem.target = self
        menu.addItem(destroyItem)
        return menu
    }

    @objc private func copyImageToPasteboard() {
        // 导出是异步的（渲染 + 编码在后台），菜单动作里开个任务等它。
        Task { @MainActor [weak self] in
            guard let self else { return }
            let data = await editor.finalPNGData()
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            guard pasteboard.setData(data, forType: .png) else { return }
            JarvisLog.notice(category: .window, event: "screenshot.pinned.copy", result: "success")
            onCopied?()
        }
    }

    @objc private func editPin() {
        onEdit?()
    }

    @objc private func toggleShadow() {
        showsShadow.toggle()
        JarvisLog.notice(
            category: .window,
            event: "screenshot.pinned.shadow",
            result: "success",
            fields: ["shows": String(showsShadow)]
        )
    }

    @objc private func destroyPin() {
        onDestroy?()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // With no annotation tool selected, the whole image is a draggable
        // pin. Once a tool is active, let the hosted SwiftUI canvas receive
        // the gesture so drawing and moving cannot conflict.
        if bounds.contains(point), editor.selectedTool == nil {
            return self
        }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        onActivate?()
        guard editor.selectedTool == nil, let window else {
            super.mouseDown(with: event)
            return
        }
        initialWindowOrigin = window.frame.origin
        initialMouseLocation = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
        guard editor.selectedTool == nil,
              let window,
              let initialWindowOrigin,
              let initialMouseLocation
        else {
            super.mouseDragged(with: event)
            return
        }

        let currentMouseLocation = NSEvent.mouseLocation
        window.setFrameOrigin(
            NSPoint(
                x: initialWindowOrigin.x + currentMouseLocation.x - initialMouseLocation.x,
                y: initialWindowOrigin.y + currentMouseLocation.y - initialMouseLocation.y
            )
        )
    }

    override func mouseUp(with event: NSEvent) {
        initialWindowOrigin = nil
        initialMouseLocation = nil
        if editor.selectedTool != nil {
            super.mouseUp(with: event)
        }
    }

    func updateZoom(_ zoom: CGFloat) {
        self.zoom = zoom
        setFrameSize(containerSize)
        needsDisplay = true
        layoutSubtreeIfNeeded()
    }

    override func layout() {
        super.layout()
        guard let canvasView = subviews.first as? ScreenshotCanvasHostingView else { return }
        canvasView.updateCanvasScale(zoom)
        canvasView.frame = NSRect(
            x: contentInset,
            y: contentInset,
            width: imageSize.width * zoom,
            height: imageSize.height * zoom
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        let imageRect = CGRect(
            x: contentInset,
            y: contentInset,
            width: imageSize.width * zoom,
            height: imageSize.height * zoom
        ).insetBy(dx: 1, dy: 1)
        let cornerRadius: CGFloat = 8
        let path = NSBezierPath(
            roundedRect: imageRect,
            xRadius: cornerRadius,
            yRadius: cornerRadius
        )

        NSColor.white.setFill()
        if showsShadow {
            // Use an even, zero-offset halo rather than a heavy downward drop
            // shadow. The user can toggle this appearance from the context menu.
            context.saveGState()
            context.setShadow(
                offset: .zero,
                blur: 34,
                color: NSColor.systemBlue.withAlphaComponent(0.34).cgColor
            )
            path.fill()
            context.restoreGState()
        } else {
            path.fill()
        }

        // 选中描边要画在图片**外面**：图片是子视图，压在容器上面，落在图片范围内的
        // 描边根本看不见（原来那条就是这么没的）。关掉阴影之后光晕也没了，这圈描边
        // 是唯一说明「这张贴图是选中的」的东西，所以它不能再跟着阴影一起消失。
        if isSelected {
            let selectionPath = NSBezierPath(rect: imageRect.insetBy(dx: -1, dy: -1))
            NSColor.systemBlue.withAlphaComponent(0.92).setStroke()
            selectionPath.lineWidth = 2
            selectionPath.stroke()
        }
    }

    private func updateShadowAppearance() {
        guard let layer else { return }
        let imageRect = CGRect(
            x: contentInset,
            y: contentInset,
            width: imageSize.width * zoom,
            height: imageSize.height * zoom
        ).insetBy(dx: 1, dy: 1)
        layer.shadowPath = CGPath(
            roundedRect: imageRect,
            cornerWidth: 8,
            cornerHeight: 8,
            transform: nil
        )
        // The halo is rendered once in draw(_:). Disable the layer shadow so
        // AppKit does not stack a second dark shadow on top of it.
        layer.shadowColor = NSColor.clear.cgColor
        layer.shadowOpacity = 0
        layer.shadowRadius = 0
        layer.shadowOffset = .zero
        layer.masksToBounds = false
    }

    private var containerSize: CGSize {
        CGSize(
            width: imageSize.width * zoom + contentInset * 2,
            height: imageSize.height * zoom + contentInset * 2
        )
    }
}

@MainActor
final class PinnedScreenshotItem {
    let id = UUID()
    let editor: ScreenshotEditorModel
    let window: PinnedScreenshotWindow
    let imageSize: CGSize
    // Keep enough transparent room for the soft halo to fade out naturally.
    // The imageFrame calculation still points to the original screenshot
    // bounds, so this does not change the pin's visible position or size.
    let contentInset: CGFloat = 40
    var containerView: PinnedScreenshotContainerView?
    var onAction: ((ScreenshotAction) -> Void)?
    private(set) var zoom: CGFloat = 1

    var imageFrame: CGRect {
        CGRect(
            x: window.frame.minX + contentInset,
            y: window.frame.minY + contentInset,
            width: imageSize.width * zoom,
            height: imageSize.height * zoom
        )
    }

    func adjustZoom(by scrollingDeltaY: CGFloat) {
        guard let nextZoom = PinnedScreenshotZoom.adjustedZoom(
            from: zoom,
            scrollingDeltaY: scrollingDeltaY,
            isWindowKey: window.isKeyWindow
        ), nextZoom != zoom else {
            return
        }

        let center = NSPoint(x: window.frame.midX, y: window.frame.midY)
        zoom = nextZoom
        let size = CGSize(
            width: imageSize.width * zoom + contentInset * 2,
            height: imageSize.height * zoom + contentInset * 2
        )
        window.setFrame(
            NSRect(
                x: center.x - size.width / 2,
                y: center.y - size.height / 2,
                width: size.width,
                height: size.height
            ),
            display: true
        )
        containerView?.updateZoom(zoom)
    }

    init(data: Data, image: NSImage, frame: CGRect) {
        imageSize = image.size
        editor = ScreenshotEditorModel(
            image: image,
            data: data,
            outputData: data,
            canvasSize: image.size,
            outputRect: CGRect(origin: .zero, size: image.size)
        )
        window = PinnedScreenshotWindow(
            contentRect: frame.insetBy(dx: -contentInset, dy: -contentInset),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.level = .screenSaver
        window.backgroundColor = .clear
        window.isOpaque = false
        window.sharingType = .readOnly
        window.hasShadow = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = false
        window.animationBehavior = .none
        window.becomesKeyOnlyIfNeeded = false
    }
}
