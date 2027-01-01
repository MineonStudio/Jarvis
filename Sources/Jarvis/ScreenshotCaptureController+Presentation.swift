import AppKit
import SwiftUI

extension SelectionOverlayWindow {
    convenience init(covering screenFrame: CGRect) {
        // NSScreen.frame is already global. Passing a screen as well makes
        // AppKit add that display's origin again on secondary monitors.
        self.init(
            contentRect: screenFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        setFrame(screenFrame, display: false)
    }
}

extension ScreenshotCaptureController {
    // MARK: - Capture and selection lifecycle

    func requestScreenCaptureAccess() -> Bool {
        screenshotService.requestScreenCaptureAccess()
    }

    var hasScreenCaptureAccess: Bool {
        screenshotService.hasScreenCaptureAccess
    }

    func openScreenCaptureSettings() {
        screenshotService.openScreenCaptureSettings()
    }

    func beginCapture(completion: @escaping (Result<ScreenshotEditingSession, Error>) -> Void) {
        guard sessionPhase == .idle else { return }
        dismissSelectionWindows()
        dismissResult()
        selectionCompletionDelivered = false
        pinNextSelectionResult = false
        let sessionID = UUID()
        activeSessionID = sessionID
        sessionPhase = .capturing

        guard !NSScreen.screens.isEmpty else {
            activeSessionID = nil
            sessionPhase = .idle
            completion(.failure(ScreenshotError.noDisplays))
            return
        }

        // 采集任务存下来：原来它不挂在任何属性上，既取消不了也没有超时——
        // 屏幕被别的采集程序占着、显示器正在重配时 SCK 会长时间不返回，应用就停在
        // 「请在屏幕上框选区域」，没有任何窗口能接 Esc，再按热键还会被"请先完成
        // 当前截图操作"拦下，只能重启。
        // Freeze on this run-loop turn so F1 doesn't wait on ScreenCaptureKit
        // or a full-screen PNG encode. Quartz can fail while a display is
        // reconfiguring; SCK remains the fallback for that case.
        do {
            let frozenScreens = try screenshotService.captureFullScreensImmediately(
                screenFrames: NSScreen.screens.map(\.frame)
            )
            presentSelection(
                frozenScreens: frozenScreens,
                sessionID: sessionID,
                completion: completion
            )
            return
        } catch {
            // 改进#11：Quartz 路径失败就静默 fallback 到 SCK，"为什么这次截图
            // 慢了几秒"失去可观测性。记一条 error，带上真实原因。
            JarvisLog.error(category: .window, event: "screenshot.capture.quartzFallback", error: error)
            // Fall through to ScreenCaptureKit.
        }

        captureTask?.cancel()
        captureTask = Task { [weak self] in
            guard let self else { return }
            // 看门狗：SCK 长时间不返回（显示器正在重配、屏幕被别的采集程序占着）时
            // 主动收场，而不是把整个截图功能锁死到重启。
            let watchdog = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self, self.activeSessionID == sessionID else { return }
                self.captureTask?.cancel()
                self.captureTask = nil
                self.activeSessionID = nil
                self.sessionPhase = .idle
                completion(.failure(ScreenshotError.captureFailed("截图超时，请重试")))
            }
            defer { watchdog.cancel() }

            do {
                let frozenScreens = try await screenshotService.captureFullScreens(
                    screenFrames: NSScreen.screens.map(\.frame)
                )
                guard !Task.isCancelled else { return }
                captureTask = nil
                presentSelection(
                    frozenScreens: frozenScreens,
                    sessionID: sessionID,
                    completion: completion
                )
            } catch {
                guard activeSessionID == sessionID else { return }
                activeSessionID = nil
                sessionPhase = .idle
                captureTask = nil
                completion(.failure(error))
            }
        }
    }

    func presentSelection(
        frozenScreens: [ScreenshotCapture],
        sessionID: UUID,
        completion: @escaping (Result<ScreenshotEditingSession, Error>) -> Void
    ) {
        guard activeSessionID == sessionID else { return }
        sessionPhase = .selecting
        // Read the window list before presenting our screen-covering panels.
        // Otherwise the overlay itself would become the frontmost window under
        // the pointer and window selection would never find the user's window.
        var windowCandidatesByScreen: [(frame: CGRect, candidates: [WindowSelectionCandidate])] = []
        for frozenScreen in frozenScreens {
            guard let screen = NSScreen.screens.first(where: { $0.frame == frozenScreen.screenFrame }) else {
                continue
            }
            windowCandidatesByScreen.append(
                (
                    frame: screen.frame,
                    candidates: WindowSelectionDetector.candidates(
                        for: screen.frame
                    )
                )
            )
        }

        NSCursor.crosshair.push()
        didPushCrosshairCursor = true

        for frozenScreen in frozenScreens {
            guard let screen = NSScreen.screens.first(where: { $0.frame == frozenScreen.screenFrame }),
                  let candidates = windowCandidatesByScreen.first(where: { $0.frame == screen.frame })?.candidates,
                  let window = makeSelectionWindow(
                      for: frozenScreen,
                      on: screen,
                      candidates: candidates,
                      sessionID: sessionID,
                      completion: completion
                  )
            else {
                continue
            }
            selectionWindows.append(window)
        }

        guard !selectionWindows.isEmpty, selectionWindows.count == frozenScreens.count else {
            cancelSelection(
                sessionID: sessionID,
                completion: completion,
                error: ScreenshotError.captureFailed("无法定位截图选区，请重试")
            )
            return
        }

        // Encode PNG off the overlay's critical path so the first crop does
        // not stall after the user finishes the selection.
        let capturesToEncode = frozenScreens
        Task.detached(priority: .utility) {
            for capture in capturesToEncode {
                _ = capture.data
            }
        }
    }

    private func makeSelectionWindow(
        for frozenScreen: ScreenshotCapture,
        on screen: NSScreen,
        candidates: [WindowSelectionCandidate],
        sessionID: UUID,
        completion: @escaping (Result<ScreenshotEditingSession, Error>) -> Void
    ) -> SelectionOverlayWindow? {
        guard frozenScreen.hasImage else { return nil }

        let window = SelectionOverlayWindow(covering: frozenScreen.screenFrame)
        window.level = .screenSaver
        window.backgroundColor = .black
        window.isOpaque = true
        window.hasShadow = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        window.acceptsMouseMovedEvents = true
        window.becomesKeyOnlyIfNeeded = false
        // A screenshot surface is an interaction layer, not a document window.
        // Disable AppKit's default window animation so F1 feels immediate.
        window.animationBehavior = .none

        let selectionView = SelectionOverlayView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            frozenCGImage: frozenScreen.cgImage,
            windowCandidates: candidates
        )
        selectionView.onFinish = { [weak self] localRect in
            self?.finishSelection(
                localRect,
                frozenScreen: frozenScreen,
                on: screen,
                sessionID: sessionID,
                completion: completion
            )
        }
        selectionView.onCancel = { [weak self] in
            self?.cancelSelection(sessionID: sessionID, completion: completion)
        }
        selectionView.onPin = { [weak self] localRect in
            self?.finishSelection(
                localRect,
                frozenScreen: frozenScreen,
                on: screen,
                sessionID: sessionID,
                pinAfterSelection: true,
                completion: completion
            )
        }
        window.onMiddleClick = { [weak selectionView] in
            selectionView?.pinHoveredWindow()
        }
        window.onEscape = { [weak self] in
            self?.cancelSelection(sessionID: sessionID, completion: completion)
        }
        window.contentView = selectionView
        window.orderFrontRegardless()
        window.makeKey()
        window.makeFirstResponder(selectionView)
        guard window.frame == frozenScreen.screenFrame else {
            window.orderOut(nil)
            window.close()
            return nil
        }
        return window
    }

    func showResult(
        _ session: ScreenshotEditingSession,
        onAction: @escaping (ScreenshotAction) -> Void,
        allowsSelectionTransform: Bool = true,
        allowsWindowDrag: Bool = true
    ) {
        guard activeSessionID == session.id else { return }
        let capture = session.frozenScreen
        guard let image = NSImage(data: capture.data) else { return }
        let shouldPinImmediately = pinNextSelectionResult
        pinNextSelectionResult = false
        dismissResult()
        sessionPhase = .editing
        activeSessionID = session.id

        let editor = ScreenshotEditorModel(
            image: image,
            data: capture.data,
            outputData: session.initialCapture.data,
            canvasSize: capture.screenFrame.size,
            outputRect: session.selectionRect
        )
        activeEditor = editor
        activeSessionAction = onAction
        let presentation = ScreenshotPresentation(
            session: session,
            capture: capture,
            editor: editor,
            onAction: onAction,
            allowsSelectionTransform: allowsSelectionTransform,
            allowsWindowDrag: allowsWindowDrag
        )
        let panels = makePresentationPanels(presentation)
        resultWindow = panels.imagePanel
        toolbarLayout = panels.toolbarLayout
        // The editing panel takes keyboard focus without activating the app,
        // which would bring its main window’s Space forward when editing ends.
        panels.imagePanel.orderFrontRegardless()
        panels.imagePanel.makeKey()

        editorObservation = editor.objectWillChange.sink { [weak self, weak editor] _ in
            DispatchQueue.main.async {
                guard let self, let editor else { return }
                self.resizeToolbar(for: editor, on: capture.screenFrame)
            }
        }

        if shouldPinImmediately {
            let frame = editor.selectionFrame(on: capture.screenFrame) ?? capture.screenFrame
            Task { @MainActor [weak self] in
                guard let self else { return }
                pinScreenshot(editor: editor, frame: frame, onAction: onAction)
            }
        }
    }

    private func makePresentationPanels(
        _ presentation: ScreenshotPresentation
    ) -> ScreenshotPresentationPanels {
        let imagePanel = makeImagePanel(presentation)
        let placement = toolbarFrame(
            for: presentation.session.selectionFrame,
            height: ScreenshotToolbarMetrics.compactHeight,
            width: ScreenshotToolbarMetrics.baseWidth
        )
        let toolbarLayout = ScreenshotToolbarLayoutModel(width: placement.rect.width)
        toolbarLayout.placesSecondaryRowAboveMain = placement.placesSecondaryRowAboveMain
        let toolbarView = makeToolbarView(
            frame: placement.rect,
            layout: toolbarLayout,
            presentation: presentation
        )
        if let canvas = imagePanel.contentView {
            let surface = ScreenshotEditingSurface(canvas: canvas, toolbar: toolbarView)
            imagePanel.contentView = surface
            surface.place(canvasFrame: presentation.capture.screenFrame, toolbarFrame: placement.rect, in: imagePanel)
            imagePanel.makeFirstResponder(canvas)
        }
        return ScreenshotPresentationPanels(imagePanel: imagePanel, toolbarLayout: toolbarLayout)
    }

    private func makeImagePanel(_ presentation: ScreenshotPresentation) -> NSPanel {
        let cancelEditing: () -> Void = { [weak self] in
            guard let self else { return }
            dismissResult()
            presentation.onAction(.cancel)
        }
        let quickCopyAndClose: () -> Void = { [weak self, weak editor = presentation.editor] in
            guard let self, let editor else { return }
            dismissResult()
            Task { @MainActor in
                await presentation.onAction(.confirm(editor.finalPNGData()))
            }
        }
        let pasteToScreen: () -> Void = { [weak self, weak editor = presentation.editor] in
            guard let self, let editor else { return }
            let frame = editor.selectionFrame(on: presentation.capture.screenFrame)
                ?? presentation.capture.screenFrame
            pinScreenshot(editor: editor, frame: frame, onAction: presentation.onAction)
        }

        let imagePanel: NSPanel
        // Only the matching panel becomes the editor. Close all others even
        // if a display moved and no panel can be reused.
        let index = selectionWindows.firstIndex { $0.frame == presentation.capture.screenFrame }
        let reusable = index.map { selectionWindows.remove(at: $0) }
        dismissSelectionWindows()
        if let selectionWindow = reusable {
            imagePanel = selectionWindow
            selectionWindow.onDoubleClick = quickCopyAndClose
            selectionWindow.onMiddleClick = pasteToScreen
            selectionWindow.onEscape = { [weak editor = presentation.editor] in
                if editor?.handleEscape() != true {
                    cancelEditing()
                }
            }
        } else {
            let screenshotPanel = ScreenshotImagePanel(
                contentRect: presentation.capture.screenFrame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            screenshotPanel.onDoubleClick = quickCopyAndClose
            screenshotPanel.onMiddleClick = pasteToScreen
            screenshotPanel.onEscape = cancelEditing
            screenshotPanel.onResignKey = { [weak editor = presentation.editor] in
                // 点出窗口也算「离开输入」。
                editor?.commitPendingEdits()
            }
            screenshotPanel.onEscapeIntercept = { [weak editor = presentation.editor] in
                editor?.handleEscape() ?? false
            }
            imagePanel = screenshotPanel
        }

        configureImagePanel(imagePanel)
        let canvasHostingView = ScreenshotCanvasHostingView(
            rootView: ScreenshotCanvasView(
                editor: presentation.editor,
                interactive: true
            ),
            editor: presentation.editor,
            allowsSelectionTransform: presentation.allowsSelectionTransform,
            allowsWindowDrag: presentation.allowsWindowDrag,
            onMiddleClick: pasteToScreen,
            onAction: { [weak self] action in
                guard let self else { return }
                handleToolbarAction(
                    action,
                    editor: presentation.editor,
                    screenFrame: presentation.capture.screenFrame,
                    onAction: presentation.onAction
                )
            }
        )
        canvasHostingView.frame = NSRect(origin: .zero, size: presentation.capture.screenFrame.size)
        canvasHostingView.autoresizingMask = NSView.AutoresizingMask(arrayLiteral: .width, .height)
        imagePanel.contentView = canvasHostingView
        imagePanel.makeFirstResponder(canvasHostingView)
        return imagePanel
    }

    private func configureImagePanel(_ imagePanel: NSPanel) {
        CaptureToolbarAppearance.shared.register(imagePanel)
        imagePanel.level = .screenSaver
        imagePanel.backgroundColor = .clear
        imagePanel.isOpaque = false
        imagePanel.hasShadow = false
        imagePanel.isMovableByWindowBackground = false
        imagePanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        imagePanel.hidesOnDeactivate = false
        imagePanel.isReleasedWhenClosed = false
        imagePanel.becomesKeyOnlyIfNeeded = false
        imagePanel.animationBehavior = .none
    }

    private func makeToolbarView(
        frame: CGRect,
        layout: ScreenshotToolbarLayoutModel,
        presentation: ScreenshotPresentation
    ) -> NSView {
        let toolbarHostingView = NSHostingView(
            rootView: ScreenshotToolbar(
                editor: presentation.editor,
                layout: layout,
                onAction: { [weak self] action in
                    self?.handleToolbarAction(
                        action,
                        editor: presentation.editor,
                        screenFrame: presentation.capture.screenFrame,
                        onAction: presentation.onAction
                    )
                }
            )
        )
        toolbarHostingView.frame = NSRect(origin: .zero, size: frame.size)
        return toolbarHostingView
    }

    private func handleToolbarAction(
        _ action: ScreenshotAction,
        editor: ScreenshotEditorModel,
        screenFrame: CGRect,
        onAction: @escaping (ScreenshotAction) -> Void
    ) {
        // 工具栏上的任何动作都意味着「这次输入结束了」：先把草稿落下去，
        // 否则点保存/撤销/完成时正在打的那段字会丢。
        editor.commitPendingEdits()
        switch action {
        case .saveRequested:
            finishToolbarAction(editor, onAction: onAction, makeAction: ScreenshotAction.save)
        case .pinRequested:
            let frame = editor.selectionFrame(on: screenFrame) ?? screenFrame
            pinScreenshot(editor: editor, frame: frame, onAction: onAction)
        case .confirmRequested:
            dismissResult()
            finishToolbarAction(editor, onAction: onAction, makeAction: ScreenshotAction.confirm)
        case .save, .confirm:
            onAction(action)
        case .cancel:
            dismissResult()
            onAction(.cancel)
        case let .tool(tool):
            resizeToolbar(for: editor, on: screenFrame)
            onAction(.tool(tool))
        case .translation, .startTranslation, .cancelTranslation, .toggleTranslationVisibility:
            handleTranslationAction(action, editor: editor)
            resizeToolbar(for: editor, on: screenFrame)
        case .pin:
            // 不应到达（#4）：工具栏的 pin 走 finishToolbarAction 带 Data 经
            // AppModel 处理；这里收到说明 action 路由错了，数据会被静默吞掉。
            assertionFailure("handleToolbarAction 不应收到 .pin")
            JarvisLog.error(category: .window, event: "screenshot.toolbar.unexpectedPin")
        default:
            handleToolbarEditorAction(action, editor: editor, onAction: onAction)
        }
    }

    private func handleTranslationAction(_ action: ScreenshotAction, editor: ScreenshotEditorModel) {
        switch action {
        case .translation, .startTranslation: editor.startTranslation()
        case .cancelTranslation: editor.cancelTranslation()
        case .toggleTranslationVisibility: editor.translationVisible.toggle()
        default: break
        }
    }

    private func finishToolbarAction(
        _ editor: ScreenshotEditorModel,
        onAction: @escaping (ScreenshotAction) -> Void,
        makeAction: @escaping (Data) -> ScreenshotAction
    ) {
        // 导出要几百毫秒到数秒，而「取消」随时可用。会话已经结束（取消/确认）之后
        // 不能再把结果交出去——否则取消过的截图照样弹保存面板，还会因为
        // editingHistoryID 已被清空而多写一条历史。
        let generation = resultGeneration
        Task { @MainActor [weak self] in
            let data = await editor.finalPNGData()
            guard let self, self.resultGeneration == generation else { return }
            onAction(makeAction(data))
        }
    }

    private func handleToolbarEditorAction(
        _ action: ScreenshotAction,
        editor: ScreenshotEditorModel,
        onAction: @escaping (ScreenshotAction) -> Void
    ) {
        switch action {
        case .undo:
            editor.undo()
            onAction(.undo)
        case .redo:
            editor.redo()
            onAction(.redo)
        default:
            break
        }
    }

    /// Reopens a persisted screenshot on the same frozen editing surface used
    /// by a fresh capture. The synthetic full-screen session keeps the editor's
    /// coordinate space identical to the PNG, so annotations are not offset on
    /// a second edit.
    func showHistoryResult(
        data: Data,
        onAction: @escaping (ScreenshotAction) -> Void
    ) {
        guard sessionPhase == .idle,
              let image = NSImage(data: data),
              image.size.width > 0,
              image.size.height > 0 else { return }

        let visibleFrame = PreviewWindowSupport.screenFrames().visible
        let frame = PreviewWindowSupport.fittedFrame(for: image.size, in: visibleFrame)
        let capture = ScreenshotCapture(data: data, screenFrame: frame)
        let session = ScreenshotEditingSession(
            id: UUID(),
            frozenScreen: capture,
            // 选区是**画布**坐标：画布是缩放后的 frame，不是原图的像素尺寸。
            // 原来这里写的是 image.size，于是图比屏幕大时选区有一部分在画布外
            // （手柄看不到），工具栏也会按原图尺寸定位、偏出画面，中键贴图更是
            // 生成一个比屏幕还大的窗口。
            selectionRect: CGRect(origin: .zero, size: frame.size),
            initialCapture: capture
        )
        activeSessionID = session.id
        showResult(session, onAction: onAction)
    }

    /// 上层要把编辑面直接拆掉时走这里（比如删掉正在编辑的那条历史），别直接调
    /// `dismissResult()`：编辑会话必须**以一条动作收场**，否则跟着会话走的东西收不到
    /// 交代——编辑面没了、动作也没来，它会一直停在「编辑中」（贴图就是这样：藏在
    /// 后面回不来，「编辑」还从此永远置灰）。
    func cancelActiveSession() {
        guard let onAction = activeSessionAction else {
            dismissResult()
            return
        }
        dismissResult()
        onAction(.cancel)
    }

    func dismissResult() {
        // 让在途的导出作废：它回来时会对不上号。
        resultGeneration += 1
        activeSessionAction = nil
        captureTask?.cancel()
        captureTask = nil
        activeEditor?.cancelTranslation()
        resultWindow?.orderOut(nil)
        resultWindow?.close()
        resultWindow = nil
        activeEditor = nil
        toolbarLayout = nil
        editorObservation?.cancel()
        editorObservation = nil
        if sessionPhase == .editing {
            sessionPhase = .idle
            activeSessionID = nil
        }
    }

    func saveWindow() -> NSWindow? {
        resultWindow
    }
}
