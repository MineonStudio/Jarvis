import AppKit
import CoreImage
import SwiftUI
import Translation

@MainActor
final class ScreenshotEditorModel: ObservableObject {
    @Published private(set) var originalImage: NSImage
    private(set) var originalData: Data
    private(set) var originalOutputData: Data
    let canvasSize: CGSize
    private var blurredImageCache: NSImage?
    private var pixelatedImageCache: NSImage?

    @Published var selectedTool: ScreenshotTool?
    @Published var selectedAnnotationID: UUID?

    /// 内联文字输入框的锚点。为 nil 表示当前没有在编辑文字。
    ///
    /// 草稿本身留在画布视图（TextEditor 直接绑定它），但「正在编辑」这件事必须在
    /// 模型里可读：Esc 的分级处理要据此决定是取消这次输入，还是退出整场截图。
    /// 正在导出（渲染 + 编码在后台跑）。导出期间禁用导出相关按钮，避免重复触发。
    @Published private(set) var isExporting = false
    @Published var textInputAnchor: CGPoint?
    /// 正在编辑的既有文字标注 id；新建时为 nil。
    @Published var editingTextID: UUID?
    /// 正在输入的文本。
    ///
    /// 放在模型里而不是视图里：编辑器没有确认按钮，「换工具 / 在别处落笔」这些
    /// 离开输入的动作都要先把草稿提交掉，而那些动作发生在模型这一层。
    @Published var textDraft = ""

    @Published var commentInputAnchor: CGPoint?
    @Published var commentBubbleOrigin: CGPoint?
    @Published var editingCommentID: UUID?
    @Published var commentDraft = ""

    @Published private(set) var selectionRect: CGRect? {
        didSet { scheduleRenderedTranslationBlocksRefresh() }
    }

    /// 译文块变化（每收到一条译文就变一次）也要重排，但同一轮里合并成一次。
    @Published var translationBlocks: [ScreenshotTranslationBlock] = [] {
        didSet { scheduleRenderedTranslationBlocksRefresh() }
    }

    var isTranslationLayoutRefreshScheduled = false
    @Published var mosaicBrushSize: CGFloat = 28
    @Published var mosaicMode: ScreenshotMosaicMode = .rectangle
    @Published var mosaicStyle: ScreenshotMosaicStyle = .blur
    @Published var arrowColor: ScreenshotTextColor = .red
    @Published var arrowLineWidth: CGFloat = ScreenshotStrokeWidth.default
    @Published var arrowHeadSize: CGFloat = 20
    @Published var arrowHeadStyle: ScreenshotArrowHeadStyle = .filled
    @Published var rectangleColor: ScreenshotTextColor = .red
    @Published var rectangleLineWidth: CGFloat = ScreenshotStrokeWidth.default
    @Published var rectangleLineStyle: ScreenshotLineStyle = .solid
    @Published var penColor: ScreenshotTextColor = .red
    @Published var penLineWidth: CGFloat = ScreenshotStrokeWidth.default
    @Published var textFontSize: CGFloat = ScreenshotTextSize.default {
        didSet { updateSelectedCommentStyle() }
    }

    @Published var textColor: ScreenshotTextColor = .red {
        didSet { updateSelectedCommentStyle() }
    }

    @Published var textBold = true
    @Published var textItalic = false
    @Published var textStrikethrough = false
    @Published private(set) var annotations: [ScreenshotAnnotation] = []
    @Published private(set) var redoStack: [[ScreenshotAnnotation]] = []
    @Published var translationMode = false
    /// 译文块的排版结果。缓存而不是每次视图更新现算——见
    /// `scheduleRenderedTranslationBlocksRefresh()`。
    /// 只能由 `refreshRenderedTranslationBlocks()` 写，别在别处赋值。
    @Published var renderedTranslationBlocks: [ScreenshotTranslationRenderBlock] = []
    @Published var translationVisible = true {
        didSet { scheduleRenderedTranslationBlocksRefresh() }
    }

    @Published var translationTargetLanguage: ScreenshotTranslationLanguage
    @Published var translationState: ScreenshotTranslationState = .idle
    @Published var translationSourceRect: CGRect? {
        didSet { scheduleRenderedTranslationBlocksRefresh() }
    }

    @Published var appleTranslationConfiguration: TranslationSession.Configuration?

    private let coordinateSpace: ScreenshotCoordinateSpace
    private let initialSelectionRect: CGRect?
    private var undoStack: [[ScreenshotAnnotation]] = []
    private var activeMoveSnapshot: [ScreenshotAnnotation]?
    var translationTask: Task<Void, Never>?
    var translationGeneration = 0
    var pendingAppleTranslationJob: ScreenshotAppleTranslationJob?
    var appleTranslationJobContinuation: CheckedContinuation<Void, Error>?
    var appleTranslationSourceBlocks: [UUID: ScreenshotOCRBlock] = [:]
    /// OCR 结果按选区缓存：换目标语言、或上次部分失败后重试时不必重跑 Vision
    /// （6K 图 0.5-2 秒加一次整图解码），识别结果只跟选区有关。
    var cachedOCR: (sourceRect: CGRect, blocks: [ScreenshotOCRBlock])?
    var translationProgress: ScreenshotTranslationProgress?
    init(
        image: NSImage,
        data: Data,
        outputData: Data,
        canvasSize: CGSize,
        outputRect: CGRect? = nil
    ) {
        originalImage = image
        originalData = data
        self.canvasSize = canvasSize
        originalOutputData = outputData
        coordinateSpace = ScreenshotCoordinateSpace(
            screenFrame: CGRect(origin: .zero, size: canvasSize),
            canvasSize: canvasSize
        )
        let canvasSelectionRect: CGRect? = if let outputRect {
            coordinateSpace.canvasRect(fromOutputRect: outputRect)
        } else {
            nil
        }
        selectionRect = canvasSelectionRect
        initialSelectionRect = canvasSelectionRect
        blurredImageCache = nil
        pixelatedImageCache = nil
        translationTargetLanguage = ScreenshotTranslationConfiguration.loadTargetLanguage()
        translationSourceRect = nil
        translationProgress = nil
    }

    deinit {
        translationTask?.cancel()
        appleTranslationJobContinuation?.resume(throwing: CancellationError())
    }
}

extension ScreenshotEditorModel {
    /// AppKit's screen coordinates use a bottom-left origin while SwiftUI's
    /// canvas uses a top-left origin. Keep the export rect in AppKit space and
    /// expose a canvas-space rect for the editing overlay and gestures.
    var editingRect: CGRect? {
        selectionRect
    }

    var outputRect: CGRect? {
        guard let selectionRect else { return nil }
        return coordinateSpace.outputRect(fromCanvasRect: selectionRect)
    }

    func updateSelectionRect(_ rect: CGRect) {
        guard let clamped = coordinateSpace.clampedCanvasRect(rect) else { return }
        guard clamped != selectionRect else { return }
        if translationSourceRect != nil || !translationBlocks.isEmpty || translationState.isRunning {
            clearTranslation()
        }
        // 选区变了，缓存的 OCR 结果就不再对应当前画面。
        invalidateCachedOCR()
        selectionRect = clamped
    }

    func selectionFrame(on screenFrame: CGRect) -> CGRect? {
        guard let outputRect else { return nil }
        return ScreenshotCoordinateSpace(
            screenFrame: screenFrame,
            canvasSize: canvasSize
        ).screenRect(fromOutputRect: outputRect)
    }

    var canUndo: Bool {
        !undoStack.isEmpty
    }

    var canRedo: Bool {
        !redoStack.isEmpty
    }

    var secondaryBarVisible: Bool {
        translationMode
            || selectedTool == .arrow
            || selectedTool == .rectangle
            || selectedTool == .pen
            || selectedTool == .mosaic
            || selectedTool == .text
            || selectedTool == .comment
    }

    var isEditingText: Bool {
        textInputAnchor != nil
    }

    /// 在指定位置开始输入一段新文字。
    func beginTextEditing(at point: CGPoint) {
        textInputAnchor = point
        editingTextID = nil
    }

    /// 重新编辑一段已有的文字：内容与样式都装回输入状态。
    ///
    /// 锚点用 `ScreenshotAnnotationText.topLeft(of:)` 反推——输入控件就摆在那个点
    /// 上，而提交时文字的左上角也落在那里，所以「点进编辑」这个动作画面上不该有
    /// 任何位移（这条以前是歪的：预览、输入控件、导出各画各的）。
    func beginTextEditing(id: UUID) {
        guard let annotation = annotations.first(where: { $0.id == id && $0.kind == .text }) else { return }
        textInputAnchor = ScreenshotAnnotationText.topLeft(of: annotation)
        editingTextID = id
        textDraft = annotation.text ?? ""
        textFontSize = annotation.fontSize
        textColor = annotation.textColor
        textBold = annotation.isBold
        textItalic = annotation.isItalic
        textStrikethrough = annotation.isStrikethrough
    }

    /// 结束内联输入（取消：草稿丢弃）。
    func endTextEditing() {
        textInputAnchor = nil
        editingTextID = nil
        textDraft = ""
    }

    /// 按住正在编辑的文字拖动：已有的标注跟着走，输入框的锚点也一起走（新建时
    /// 只有锚点）。编辑器允许这么拖，是因为拖动被优先识别成「移动这段文字」，
    /// 而不是框选文字。
    func moveTextEditing(by delta: CGPoint) {
        if let editingTextID, annotations.contains(where: { $0.id == editingTextID }) {
            // 内部会把锚点一起同步过去。
            moveAnnotation(id: editingTextID, by: delta)
        } else if let anchor = textInputAnchor {
            textInputAnchor = CGPoint(x: anchor.x + delta.x, y: anchor.y + delta.y)
        }
    }

    /// 结束内联输入并把草稿落到标注上。
    ///
    /// - Returns: 是否真的落下了内容（空草稿只是收起输入框）。
    @discardableResult
    func commitTextEditing() -> Bool {
        guard let anchor = textInputAnchor else { return false }
        let text = textDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let editingID = editingTextID
        endTextEditing()
        guard !text.isEmpty else { return false }
        // 找不到目标（编辑期间那条标注被撤掉/删掉了）就当作新的一段落下来：
        // `updateText` 对找不到的 id 是静默返回，用户打过的字会连同这次输入一起没了。
        if let editingID, annotations.contains(where: { $0.id == editingID && $0.kind == .text }) {
            updateText(id: editingID, text: text, alignedAtLeft: anchor)
        } else {
            addText(alignedAtLeft: anchor, text: text)
        }
        return true
    }

    /// Esc 的分级处理：正在输入文字就先取消这次输入；选中了标注就取消选中；
    /// 两者都没有才把手交给调用方去结束整场截图。
    ///
    /// 原来所有 Esc 都直达「结束整场」——打字打到一半本能按 Esc，整张截图连同
    /// 已经画好的标注一起没了。
    /// - Returns: 这次 Esc 是否已经被消化。
    @discardableResult
    func handleEscape() -> Bool {
        if selectedTool == .eyedropper {
            selectTool(nil)
            return true
        }
        if isEditingComment {
            endCommentEditing()
            return true
        }
        if isEditingText {
            endTextEditing()
            return true
        }
        if selectedAnnotationID != nil {
            clearSelection()
            return true
        }
        return false
    }

    func selectTool(_ tool: ScreenshotTool?) {
        // 换工具时把正在输入的文字落下去：编辑器没有确认按钮，换工具就是提交时机。
        // （顺带保证锚点不会留在模型里——Esc 的第一步会被一个不存在的「正在输入」
        // 永远吃掉。）
        commitPendingEdits()
        selectedTool = tool
        translationMode = false
        if tool != .text {
            selectedAnnotationID = nil
        }
    }

    func addText(alignedAtLeft point: CGPoint, text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        var annotation = ScreenshotAnnotation(
            kind: .text,
            points: [point],
            text: text,
            brushSize: 0,
            fontSize: textFontSize,
            textColor: textColor,
            isBold: textBold,
            isItalic: textItalic,
            isStrikethrough: textStrikethrough
        )
        annotation.points = [textCenter(alignedAtLeft: point, for: annotation)]
        append(annotation)
    }

    func beginMove(id: UUID) {
        guard annotations.contains(where: { $0.id == id }) else { return }
        selectedAnnotationID = id
        activeMoveSnapshot = annotations
    }

    func moveAnnotation(
        id: UUID, by delta: CGPoint, within constraint: CGRect? = nil,
        commentPart: ScreenshotCommentPart? = nil
    ) {
        guard let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        if annotations[index].kind == .comment, let commentPart {
            let rect = constraint ?? commentEditingRect
            let pointIndex = commentPart == .anchor ? 0 : 1
            let current = annotations[index].points[pointIndex]
            let proposed = CGPoint(x: current.x + delta.x, y: current.y + delta.y)
            annotations[index].points[pointIndex] = commentPart == .anchor
                ? ScreenshotCommentLayout.clampedAnchor(proposed, in: rect)
                : ScreenshotCommentLayout.clampedOrigin(
                    proposed, size: ScreenshotCommentLayout.bubbleRect(of: annotations[index]).size, in: rect
                )
            return
        }
        var adjustedDelta = delta
        if let constraint {
            let bounds = annotations[index].bounds
            if bounds.minX + adjustedDelta.x < constraint.minX {
                adjustedDelta.x += constraint.minX - (bounds.minX + adjustedDelta.x)
            }
            if bounds.maxX + adjustedDelta.x > constraint.maxX {
                adjustedDelta.x -= (bounds.maxX + adjustedDelta.x) - constraint.maxX
            }
            if bounds.minY + adjustedDelta.y < constraint.minY {
                adjustedDelta.y += constraint.minY - (bounds.minY + adjustedDelta.y)
            }
            if bounds.maxY + adjustedDelta.y > constraint.maxY {
                adjustedDelta.y -= (bounds.maxY + adjustedDelta.y) - constraint.maxY
            }
        }
        annotations[index].points = annotations[index].points.map {
            CGPoint(x: $0.x + adjustedDelta.x, y: $0.y + adjustedDelta.y)
        }
        // 正在编辑的那段文字被拖走时，输入框的锚点要跟着走：否则提交时
        // `updateText(alignedAtLeft:)` 会拿旧锚点把它拽回原位——看起来就是
        // 「拖了，然后又弹回去了」。
        if editingTextID == id, let anchor = textInputAnchor {
            textInputAnchor = CGPoint(
                x: anchor.x + adjustedDelta.x,
                y: anchor.y + adjustedDelta.y
            )
        }
    }

    func endMove() {
        guard let snapshot = activeMoveSnapshot else { return }
        activeMoveSnapshot = nil
        guard snapshot != annotations else { return }
        undoStack.append(snapshot)
        redoStack.removeAll()
    }

    func textAnnotation(at point: CGPoint) -> UUID? {
        annotations.reversed().first { annotation in
            annotation.kind == .text
                && annotation.bounds.insetBy(dx: -8, dy: -8).contains(point)
        }?.id
    }

    func updateText(id: UUID, text: String, alignedAtLeft point: CGPoint?) {
        guard let index = annotations.firstIndex(where: { $0.id == id && $0.kind == .text }) else { return }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            deleteAnnotation(id: id)
            return
        }
        var updated = annotations[index]
        updated.text = text
        updated.fontSize = textFontSize
        updated.textColor = textColor
        updated.isBold = textBold
        updated.isItalic = textItalic
        updated.isStrikethrough = textStrikethrough
        if let point {
            updated.points = [textCenter(alignedAtLeft: point, for: updated)]
        }
        guard updated != annotations[index] else { return }
        recordBeforeMutation()
        annotations[index] = updated
        redoStack.removeAll()
    }

    /// 把「左上角锚点」换成标注的中心点。
    ///
    /// 约定：调用方给的 `point` 就是文字的**左上角**——渲染端画在
    /// `center - size/2 + 9`，这两个 9 正好把它抵回来。这样输入时的光标位置
    /// （输入控件把内边距归零，文字起点就是锚点）和确认后文字落下的位置完全一致。
    private func textCenter(alignedAtLeft point: CGPoint, for annotation: ScreenshotAnnotation) -> CGPoint {
        CGPoint(
            x: point.x + annotation.textSize.width / 2 - 9,
            y: point.y + annotation.textSize.height / 2 - 9
        )
    }

    func replaceComment(_ comment: ScreenshotAnnotation) {
        guard let index = annotations.firstIndex(where: { $0.id == comment.id }),
              annotations[index] != comment else { return }
        recordBeforeMutation()
        annotations[index] = comment
        redoStack.removeAll()
    }

    func deleteSelectedAnnotation() {
        guard let selectedAnnotationID else { return }
        deleteAnnotation(id: selectedAnnotationID)
    }

    func deleteAnnotation(id: UUID) {
        if editingCommentID == id {
            endCommentEditing()
        }
        guard annotations.contains(where: { $0.id == id }) else { return }
        recordBeforeMutation()
        annotations.removeAll { $0.id == id }
        if selectedAnnotationID == id {
            selectedAnnotationID = nil
        }
        redoStack.removeAll()
    }

    func duplicateSelectedAnnotation() {
        guard let selectedAnnotationID,
              var copy = annotations.first(where: { $0.id == selectedAnnotationID }) else { return }
        recordBeforeMutation()
        copy.id = UUID()
        if copy.kind == .comment {
            copy.commentNumber = nextCommentNumber
        }
        copy.points = copy.points.map { CGPoint(x: $0.x + 16, y: $0.y + 16) }
        if copy.kind == .comment {
            copy.points[0] = ScreenshotCommentLayout.clampedAnchor(copy.start, in: commentEditingRect)
            copy.points[1] = ScreenshotCommentLayout.clampedOrigin(
                copy.end, size: ScreenshotCommentLayout.bubbleRect(of: copy).size, in: commentEditingRect
            )
        }
        annotations.append(copy)
        self.selectedAnnotationID = copy.id
        redoStack.removeAll()
    }

    func clearSelection() {
        selectedAnnotationID = nil
        activeMoveSnapshot = nil
    }
}

extension ScreenshotEditorModel {
    func mosaicImage(style: ScreenshotMosaicStyle) -> NSImage? {
        switch style {
        case .blur:
            if blurredImageCache == nil {
                blurredImageCache = Self.makeFilteredImage(
                    originalImage,
                    filterName: "CIGaussianBlur",
                    value: 12
                )
            }
            return blurredImageCache
        case .pixelate:
            if pixelatedImageCache == nil {
                pixelatedImageCache = Self.makePixelatedImage(originalImage, scale: 14)
            }
            return pixelatedImageCache
        }
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        // 拖动还没结束时按 ⌘Z：过期快照会入栈并把重做历史清空。放在 popLast 之后
        // 才能保证「栈是空的」那一下不会把进行中的拖动变成永远撤销不掉。
        activeMoveSnapshot = nil
        redoStack.append(annotations)
        annotations = previous
        selectedAnnotationID = nil
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        activeMoveSnapshot = nil
        undoStack.append(annotations)
        annotations = next
        selectedAnnotationID = nil
    }

    var hasVisualEdits: Bool {
        !annotations.isEmpty
            || selectionRect != initialSelectionRect
            || (translationVisible && !translationBlocks.isEmpty)
    }

    func finalPNGData() async -> Data {
        commitPendingEdits()
        guard hasVisualEdits else { return originalOutputData }
        return await renderedPNGData() ?? originalOutputData
    }

    /// 导出用的 PNG。
    ///
    /// 渲染与编码都在后台任务上跑：6K 画布上整段是几百毫秒到数秒的量级，压在主
    /// 线程就是点「完成」之后界面直接卡死几秒。
    func renderedPNGData() async -> Data? {
        commitPendingEdits()
        // 排版是合并刷新的，导出前先确保拿到的是最新结果。
        refreshRenderedTranslationBlocks()
        isExporting = true
        defer { isExporting = false }
        return await renderCurrentCanvas()
    }

    func append(_ annotation: ScreenshotAnnotation) {
        recordBeforeMutation()
        annotations.append(annotation)
        redoStack.removeAll()
    }

    func recordBeforeMutation() {
        undoStack.append(annotations)
    }
}
