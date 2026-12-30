import AppKit
import TipusCore

final class EditorView: NSView {

    enum Tool: Int {
        case select = 0
        case pen = 1
        case hand = 2
        case zoom = 3
        case knife = 4
        case rectangle = 5
        case ellipse = 6
        case measure = 7
        case text = 8
        case rotate, scale, plugin
        case allLayers, lasso, eraser, pencil, pixel, annotation, superTool, instructor
    }

    /// Kerning shown on the line and its shortcuts: off, on, or on with the
    /// spacing shortcuts locked.
    enum KerningMode { case off, on, locked }

    let pluginTool = EditorPluginTool()
    let reporters = EditorReporters()
    var session: FontSession
    var editPasteboard: NSPasteboard = .general
    var shortcutBindings: ShortcutBindings?
    var toolChoices: [Tool: Tool] = [:]
    var eraserGesture: EraserGesture?
    var sketch: SketchGesture?
    var lassoPoints: [CGPoint] = []
    let toolPalette = CanvasToolPalette()
    var hoverNode: NodeRef?
    private var trackingNodes: NSTrackingArea?
    private var penContext: DrawingContext?
    private var commandDown = false
    var tool: Tool = .select {
        didSet {
            if let group = Tool.groups.first(where: { $0.contains(tool) }) {
                toolChoices[group[0]] = tool
            }
            cancelDrawing()
            toolPalette.update(in: self)
            shapeDrag = nil
            if tool != .plugin { pluginTool.item = nil }
            transformGesture = nil
            penPathIndex = nil
            if tool == .text {
                endSpacePreview()
                caret = min(activePosition, lineNames.count)
                escapeReturnsToText = false
            }
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
            onToolChanged?(tool)
        }
    }
    var transformGesture: TransformGesture?
    var resizeGesture: ResizeGesture?
    var onResizePreview: ((Layer?) -> Void)?
    private var hoveredGrip: ResizeFrame.Grip?
    var effectivePivot: (() -> CGPoint)?
    var hasFreePivot: (() -> Bool)?
    var onFitStep: ((Int) -> Void)?
    var onSetPivot: ((CGPoint) -> Void)?

    /// A draft from Dados da fonte. Never put intermediate keystrokes on the undo stack.
    var metricPreviewMaster: String?
    var metricPreview: FontDocument? { didSet { needsDisplay = true } }
    var showAnnotations = true { didSet { needsDisplay = true } }
    var showPixelPreview = false { didSet { needsDisplay = true } }
    var showGroupMembers = false { didSet { needsDisplay = true } }
    static let stemPreference = "Tipus.ShowStemThicknessOnHover"
    var showStemThickness = UserDefaults.standard.object(forKey: EditorView.stemPreference) as? Bool ?? true {
        didSet { if !showStemThickness { clearStemProbe() } }
    }
    var showCenterStems = false { didSet { needsDisplay = true } }
    var stemProbe: StemProbe?
    var hoverStem: StemProbe.Span?
    var showNodes = true { didSet { needsDisplay = true } }
    var showHandles = true { didSet { needsDisplay = true } }
    var showMetricNames = false { didSet { needsDisplay = true } }
    var showAnchors = true { didSet { needsDisplay = true } }
    var showData = true { didSet { needsDisplay = true } }
    var showGuides = true { didSet { needsDisplay = true } }
    var showMeasurement = false { didSet { needsDisplay = true } }
    var showBounds = true {
        didSet {
            if !showBounds { cancelResize(); hoveredGrip = nil }
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }
    var showLayerBounds = false { didSet { needsDisplay = true } }
    var showCompatibility = true { didSet { needsDisplay = true } }
    var showDistance = false { didSet { needsDisplay = true } }
    var onReferenceChange: (() -> Void)?
    var showAllMasters: Bool {
        get { session.font.masters.allSatisfy { session.layerReferences.visible($0.id, in: session.font) } }
        set {
            for master in session.font.masters {
                session.layerReferences.setVisible(newValue, layer: master.id, in: session.font)
            }
            onReferenceChange?()
            needsDisplay = true
        }
    }
    var showMetrics = true {
        didSet { needsDisplay = true }
    }
    // Keep the drawing canvas clear without hiding color artwork or the
    // text preview. The fill button remembers each context independently.
    private var outlineFill = false
    private var previewFill = true
    private var usesPreviewFill: Bool {
        if tool == .text { return true }
        guard !session.editingBackground, let layer = session.currentLayer else { return false }
        return layer.isPaintLayer || layer.colorPaletteIndex(formatVersion: session.font.sourceFormatVersion) != nil
    }
    var onFillChanged: ((Bool) -> Void)?
    var showFill: Bool {
        get { usesPreviewFill ? previewFill : outlineFill }
        set {
            if usesPreviewFill { previewFill = newValue } else { outlineFill = newValue }
            onFillChanged?(newValue)
            needsDisplay = true
        }
    }
    // Base URL for relative image links in the editing session.
    var imageDocumentURL: URL?
    let referenceImagePreview = EditorReferenceImage()
    var showReferenceImage = true {
        didSet { needsDisplay = true }
    }
    /// View → Show Background: the background behind the layer (or the layer
    /// behind the background while editing it).
    var showBackground = false {
        didSet { needsDisplay = true }
    }
    /// View → Show Hints: PostScript and node-based TrueType hints.
    var showHints = true {
        didSet { needsDisplay = true }
    }
    /// Double click on an anchor: rename it (anchor index).
    var onRenameAnchor: ((Int) -> Void)?
    var onZoomChanged: ((CGFloat) -> Void)?
    var onToolChanged: ((Tool) -> Void)?

    /// Glyph names of the active tab's text, laid out on the line around the
    /// glyph being edited, and that glyph's position in it.
    var lineNames: [String] = [] {
        didSet { needsDisplay = true }
    }
    var activePosition = 0
    var trailingCaret = false
    var automaticDirection = false {
        didSet { trailingCaret = false; needsDisplay = true }
    }
    var writingDirection: EditLineDirection = .leftToRight {
        didSet { needsDisplay = true }
    }
    var positioningFeatures = EditLineFeatures.all {
        didSet { needsDisplay = true }
    }
    var kerningMode = KerningMode.on {
        didSet { needsDisplay = true }
    }
    /// Text tool caret and selected stretch (positions between glyphs, 0 is
    /// before the first one).
    var textSelection = EditTextSelection(caret: 0) {
        didSet { trailingCaret = false; needsDisplay = true }
    }
    /// The caret; setting it drops the selected stretch.
    var caret: Int {
        get { textSelection.caret }
        set { textSelection = EditTextSelection(caret: newValue) }
    }
    /// The text tool changed the line: new glyph names and the active position.
    var onLineEdited: ((_ names: [String], _ active: Int) -> Void)?
    /// Another glyph of the line became the one being edited.
    var onActivePositionChanged: ((Int) -> Void)?
    /// Editing was entered from the text tool (Esc or double click), so Esc
    /// with nothing selected goes back to it.
    var escapeReturnsToText = false
    /// The mouse is selecting a stretch of text (text tool).
    var textDragging = false
    /// Glyph indices in the order the font view shows them (⇧Home/⇧End).
    var visibleGlyphOrder: (() -> [Int])?

    var scale: CGFloat = 1 { didSet { if scale != oldValue { clearStemHover() } } }
    var origin: CGPoint = .zero { didSet { if origin != oldValue { clearStemHover() } } }
    var lastGlyphIndex: Int = -1
    private var lastMasterID: String = ""
    private var needsInitialFit = true

    /// The selection rectangle was started with ⇧: it toggles what it covers.
    private var marqueeToggles = false
    /// Pen tool: the handle pulled out of the last node, for the next segment.
    private var penOutgoing: CGPoint?
    /// Pen tool: the mouse is still down on the node just placed.
    private var penDragging = false
    /// Where a drag of the selection started (font units).
    private var dragLastPoint: CGPoint?
    /// How far the current drag has moved the selection so far.
    private var dragApplied = CGPoint.zero
    /// The node under the pointer when a drag started, and where it was: it
    /// snaps to metrics and other nodes.
    private var dragSnapNode: (ref: NodeRef, x: Double, y: Double)?
    /// The x and/or y the dragged node snapped to (drawn as lines while dragging).
    private var snapLines: (x: Double?, y: Double?) = (nil, nil)
    private var dragNeedsSnapshot = false
    /// A curve segment being dragged (its handles follow the pointer).
    private var segmentDrag: (path: Int, end: Int)?
    /// A click on a selected outline narrows the selection only if the
    /// pointer comes back up without moving the outline.
    private var pendingSegmentSelection: (nodes: Set<NodeRef>, curveEnd: NodeRef?)?
    /// The outline as it was when a segment drag started, drawn as a reference.
    private var dragOriginal: CGPath?
    private var marqueeStart: CGPoint?
    /// Drag of the knife, rectangle or ellipse tool, in font units.
    private var shapeDrag: (start: CGPoint, end: CGPoint)?
    // Keep the unsnapped pointer so releasing Shift can recover the free drag.
    private var shapeConstrained = false
    private var marqueeCurrent: CGPoint?
    var onSpacePreviewChanged: ((Bool) -> Void)?
    var isPreviewingDrawing: Bool { spaceDown }
    private var spaceDown = false {
        didSet {
            guard spaceDown != oldValue else { return }
            clearStemHover()
            needsDisplay = true
            toolPalette.setPreviewing(spaceDown)
            onSpacePreviewChanged?(spaceDown)
        }
    }
    private var panLastPoint: CGPoint?
    var penPathIndex: Int? {
        didSet {
            penContext = penPathIndex == nil ? nil : DrawingContext(session)
            if penPathIndex == nil { penOutgoing = nil; penDragging = false }
        }
    }

    init(session: FontSession) {
        self.session = session
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    var zoomPercent: CGFloat { scale * 100 }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        if let window {
            center.addObserver(self, selector: #selector(cancelPan(_:)),
                               name: NSWindow.didResignKeyNotification, object: window)
        } else {
            cancelPan()
        }
        needsInitialFit = true
        fitToView()
    }

    override func layout() {
        super.layout()
        toolPalette.layout(in: self)
        if needsInitialFit {
            fitToView()
        }
    }

    private func cancelDrawing() {
        clearStemHover()
        cancelResize()
        hoveredGrip = nil
        sketch = nil
        eraserGesture = nil
        hoverNode = nil
        shapeDrag = nil
        marqueeStart = nil
        marqueeCurrent = nil
        lassoPoints.removeAll()
        dragLastPoint = nil
        dragSnapNode = nil
        dragOriginal = nil
        segmentDrag = nil
        pendingSegmentSelection = nil
        snapLines = (nil, nil)
        penDragging = false
        needsDisplay = true
    }

    private func validateDrawingContext() {
        let context = DrawingContext(session)
        if let penContext, context != penContext { penPathIndex = nil }
        if let sketch, context != sketch.context { cancelDrawing() }
        if let eraserGesture, !eraserGesture.matches(session) { cancelDrawing() }
        if let resizeGesture, !resizeGesture.matches(session) { cancelResize() }
        if toolPalette.selection?.context != context { toolPalette.selection = nil }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingNodes { removeTrackingArea(trackingNodes) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingNodes = area
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let grip = commandDown ? nil : resizeHandle(at: point)?.grip
        if hoveredGrip != grip {
            hoveredGrip = grip
            editorCursor.set()
            needsDisplay = true
        }
        updateStemHover(at: grip == nil ? point : nil)
        if grip != nil { return }
        guard tool == .superTool else { return super.mouseMoved(with: event) }
        let ref = hitNode(at: convert(event.locationInWindow, from: nil))
        if hoverNode != ref { hoverNode = ref; needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        clearStemHover()
        if hoveredGrip != nil { hoveredGrip = nil; needsDisplay = true }
        if hoverNode != nil { hoverNode = nil; needsDisplay = true }
    }

    // MARK: - Coordinates

    func toView(_ p: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + p.x * scale, y: origin.y + p.y * scale)
    }

    func toView(_ p: CGPointLike) -> CGPoint {
        toView(CGPoint(x: p.x, y: p.y))
    }

    func toFont(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - origin.x) / scale, y: (p.y - origin.y) / scale)
    }

    // MARK: - Layout changes

    func glyphDidChange() {
        clearStemProbe()
        validateDrawingContext()
        if hoveredGrip != nil { hoveredGrip = nil; window?.invalidateCursorRects(for: self) }
        if lastGlyphIndex != session.currentGlyphIndex || lastMasterID != session.currentMasterID {
            // Keep a comparison registered while moving between weights.
            let sameGlyph = lastGlyphIndex == session.currentGlyphIndex && lastMasterID != session.currentMasterID
            lastGlyphIndex = session.currentGlyphIndex
            lastMasterID = session.currentMasterID
            penPathIndex = nil
            if sameGlyph && !needsInitialFit { needsDisplay = true; return }
            needsInitialFit = true
            fitToView()
        } else {
            needsDisplay = true
        }
    }

    func fitToView() {
        guard bounds.width > 10, bounds.height > 10 else {
            needsInitialFit = true
            return
        }
        needsInitialFit = false
        var minX = 0.0, maxX = 600.0, minY = -200.0, maxY = 800.0
        if let layer = session.currentLayer,
           let master = session.font.masters.first(where: { $0.id == layer.layerId }) {
            maxX = max(1, layer.width)
            minY = min(minY, master.descender)
            maxY = max(maxY, master.ascender)
            if let b = session.font.bounds(of: layer) {
                minX = min(minX, b.minX)
                maxX = max(maxX, b.maxX)
                minY = min(minY, b.minY)
                maxY = max(maxY, b.maxY)
            }
        }
        let contentW = CGFloat(max(1, maxX - minX))
        let contentH = CGFloat(max(1, maxY - minY))
        let padding: CGFloat = 68
        let sx = (bounds.width - padding * 2) / contentW
        let sy = (bounds.height - padding * 2) / contentH
        scale = max(0.02, min(8, min(sx, sy)))
        origin = CGPoint(x: (bounds.width - contentW * scale) / 2 - CGFloat(minX) * scale,
                         y: (bounds.height - contentH * scale) / 2 - CGFloat(minY) * scale)
        notifyZoom()
        needsDisplay = true
    }

    func zoom(by factor: CGFloat, around point: CGPoint? = nil) {
        needsInitialFit = false
        let anchor = point ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let before = toFont(anchor)
        scale = max(0.02, min(12, scale * factor))
        origin = CGPoint(x: anchor.x - before.x * scale, y: anchor.y - before.y * scale)
        notifyZoom()
        needsDisplay = true
    }

    func setZoomPercent(_ percent: CGFloat, around point: CGPoint? = nil) {
        needsInitialFit = false
        let anchor = point ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let before = toFont(anchor)
        scale = max(0.02, min(12, percent / 100))
        origin = CGPoint(x: anchor.x - before.x * scale, y: anchor.y - before.y * scale)
        notifyZoom()
        needsDisplay = true
    }

    private func notifyZoom() {
        onZoomChanged?(scale * 100)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        // Glyphs of the line reach past the view; keep them inside it.
        NSBezierPath(rect: bounds).addClip()
        UI.canvasBackground.setFill()
        bounds.fill()

        guard let layer = resizeGesture?.preview ?? transformGesture?.preview ?? eraserGesture?.preview ?? session.currentLayer, let glyph = session.currentGlyph else {
            drawEmptyState()
            return
        }

        let metricFont = metricPreview ?? session.font
        let master = metricFont.masters.first { $0.id == (metricPreviewMaster ?? layer.layerId) }
            ?? metricFont.masters.first { $0.id == session.currentMasterID } ?? metricFont.primaryMaster
        let items = lineItems
        let active = activeItemIndex(in: items)
        if tool == .text && lineNames.isEmpty {
            let insertion = NSBezierPath()
            insertion.move(to: origin)
            insertion.line(to: CGPoint(x: origin.x, y: origin.y + scale * CGFloat(master?.capHeight ?? 700)))
            NSColor.controlAccentColor.setStroke()
            insertion.stroke()
            return
        }
        if spaceDown {
            if let active { drawNeighbours(items: items, active: active, ink: .textColor) }
            drawOutline(layer: layer, preview: true)
            return
        }
        // Shade outside the line of the glyph being edited.
        let span: (Double, Double)
        var verticalSpan: (bottom: Double, top: Double)?
        if verticalText, let active {
            let item = items[active]
            let column = items.filter { !$0.isLineBreak && abs($0.centerX - item.centerX) < 0.0001 }
            let half = Double(session.font.unitsPerEm) / 2
            span = (item.width / 2 - half, item.width / 2 + half)
            verticalSpan = ((column.last?.bottomY ?? item.bottomY) - item.y, (column.first?.topY ?? item.topY) - item.y)
        } else if let active {
            let line = items.filter { $0.y == items[active].y && !$0.isLineBreak }
            span = ((line.map(\.x).min() ?? 0) - items[active].drawX,
                    (line.map(\.maxX).max() ?? layer.width) - items[active].drawX)
        } else {
            span = (0, layer.width)
        }
        if tool != .text, showReferenceImage,
           let image = GlyphsReferenceImage(layer: layer) {
            referenceImagePreview.draw(image, document: imageDocumentURL, origin: origin, scale: scale)
        }
        if showsGlyphGuide(for: glyph, layer: layer) {
            GlyphGuide.draw(glyph, width: layer.width, master: master, origin: origin, scale: scale)
        }
        drawGrid()
        drawMetrics(layer: layer, master: master, span: span, verticalSpan: verticalSpan)
        if tool == .text, active != nil { drawTextSelection(items: items) }
        if let active { drawNeighbours(items: items, active: active) }
        if tool != .text { drawOtherMasters(glyph, excluding: layer) }
        drawBackgroundReference()
        if showHints || tool == .instructor, tool != .text { drawHints(layer: layer, master: master) }
        if showGuides, tool != .text { drawGuides(layer: layer, master: master) }
        drawSnapLines()
        drawDragOriginal()
        drawOutline(layer: layer)
        resizeFrame(for: layer)?.draw(active: resizeGesture?.grip ?? hoveredGrip)
        if tool == .text {
            if active != nil {
                drawCaret(items: items)
                drawKerningValues(items: items)
            }
        } else {
            if showCompatibility { drawCompatibilityMarks(glyph: glyph, layer: layer) }
            drawSelectedComponents(layer: layer)
            if showNodes {
                drawNodes(layer: layer)
                if tool == .pen, showHandles, let penPathIndex, let penOutgoing, layer.paths.indices.contains(penPathIndex) {
                    drawPenHandles(layer.paths[penPathIndex], outgoing: penOutgoing)
                }
            }
            drawEraser()
            drawSketch()
            if tool == .superTool { drawLocalMeasurement(layer) }
            if tool == .instructor { drawInstructorPreview(layer) }
            if showAnchors { drawAnchors(layer: layer) }
            drawMenuOverlays(layer, master: master)
        }
        reporters.draw(glyph: glyph.name, layer: layer, in: self)
        drawTransformPivot()
        drawMarquee()
        drawShapeDrag()
        drawResizeFeedback(layer)
        drawStemHover()
        if showData { drawHUD(glyph: glyph, layer: layer, master: master) }
    }

    private func showsGlyphGuide(for glyph: Glyph, layer: Layer) -> Bool {
        guard tool != .text, !session.editingBackground, !layer.isPaintLayer,
              layer.colorPaletteIndex(formatVersion: session.font.sourceFormatVersion) == nil,
              layer.paths.allSatisfy({ $0.nodes.isEmpty }), layer.components.isEmpty else { return false }
        return !glyph.layers.contains { other in
            if other.layerId != layer.layerId && other.hasDrawing &&
                session.layerReferences.visible(other.layerId, in: session.font) { return true }
            return other.associatedMasterId == session.currentMasterID &&
                (other.isPaintLayer || other.colorPaletteIndex(formatVersion: session.font.sourceFormatVersion) != nil) &&
                (!other.paths.isEmpty || !other.components.isEmpty)
        }
    }

    /// Preview of the knife line or the rectangle/ellipse being drawn.
    private func drawShapeDrag() {
        guard let drag = shapeDrag else { return }
        if tool == .measure { return drawMeasurement(drag.start, drag.end) }
        let box = shapeCorners(from: drag.start, to: drag.end, constrained: shapeConstrained)
        let a = toView(box.start), b = toView(box.end)
        let path: NSBezierPath
        switch tool {
        case .knife, .plugin:
            path = NSBezierPath()
            path.move(to: a)
            path.line(to: b)
        case .ellipse:
            path = NSBezierPath(ovalIn: NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)))
        default:
            path = NSBezierPath(rect: NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)))
        }
        NSColor.systemOrange.setStroke()
        path.lineWidth = 1
        path.setLineDash([4, 3], count: 2, phase: 0)
        path.stroke()
    }

    /// Measuring line: crossings with the outline, distances between them, and
    /// the total length and angle at the end.
    func drawMeasurement(_ start: CGPoint, _ end: CGPoint) {
        let a = toView(start), b = toView(end)
        let line = NSBezierPath()
        line.move(to: a)
        line.line(to: b)
        line.lineWidth = 1
        Tokens.amber.setStroke()
        line.stroke()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.white, .backgroundColor: Tokens.amber,
        ]
        func label(_ text: String, at p: CGPoint) {
            let size = (text as NSString).size(withAttributes: attributes)
            (" \(text) " as NSString).draw(at: NSPoint(x: p.x - size.width / 2 - 3, y: p.y - size.height / 2), withAttributes: attributes)
        }
        func fmt(_ v: Double) -> String { abs(v - v.rounded()) < 0.05 ? String(Int(v.rounded())) : String(format: "%.1f", v) }
        var points = [CGPointLike(x: Double(start.x), y: Double(start.y))]
        if let layer = session.currentLayer {
            points += session.font.measureCrossings(layer: layer, from: points[0],
                                                     to: CGPointLike(x: Double(end.x), y: Double(end.y)))
        }
        for p in points.dropFirst() {
            let v = toView(p)
            let dot = NSBezierPath(ovalIn: NSRect(x: v.x - 3, y: v.y - 3, width: 6, height: 6))
            Tokens.amber.setFill()
            dot.fill()
        }
        // Distances between consecutive crossings.
        for (p, q) in zip(points.dropFirst(), points.dropFirst(2)) {
            let mid = toView(CGPointLike(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2))
            label(fmt(hypot(q.x - p.x, q.y - p.y)), at: mid)
        }
        let dx = Double(end.x - start.x), dy = Double(end.y - start.y)
        label("\(fmt(hypot(dx, dy)))  \(fmt(atan2(dy, dx) * 180 / .pi))°", at: CGPoint(x: b.x, y: b.y + 14))
    }

    private func drawEmptyState() {
        let text = "Selecione um glifo"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let size = text.size(withAttributes: attrs)
        text.draw(at: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
                  withAttributes: attrs)
    }

    /// Metric lines; the area outside the line of glyphs (`span`, relative to
    /// the glyph being edited) is shaded.
    private func drawMetrics(layer: Layer, master: FontMaster?, span: (Double, Double),
                             verticalSpan: (bottom: Double, top: Double)?) {
        guard showMetrics, let master else { return }
        let width = max(bounds.width, 1)

        let leftX = toView(CGPoint(x: span.0, y: 0)).x
        let rightX = toView(CGPoint(x: span.1, y: 0)).x
        let bottomY = toView(CGPoint(x: 0, y: verticalSpan?.bottom ?? master.descender)).y
        let topY = toView(CGPoint(x: 0, y: verticalSpan?.top ?? master.ascender)).y

        UI.canvasOutside.setFill()
        if leftX > 0 { NSRect(x: 0, y: 0, width: leftX, height: bounds.height).fill() }
        if rightX < bounds.width {
            NSRect(x: rightX, y: 0, width: bounds.width - rightX, height: bounds.height).fill()
        }
        if topY < bounds.height {
            NSRect(x: 0, y: topY, width: width, height: bounds.height - topY).fill()
        }
        if bottomY > 0 {
            NSRect(x: 0, y: 0, width: width, height: bottomY).fill()
        }

        let metrics = (metricPreview ?? session.font).drawingMetrics(of: master)
        // The colored zone belongs to the edited glyph, not to the line or
        // the full viewport. A negative over extends below the metric.
        let zoneLeft = toView(CGPoint(x: 0, y: 0)).x
        let zoneRight = toView(CGPoint(x: layer.width, y: 0)).x
        let tint = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 1, green: 0.73, blue: 0.41, alpha: 0.19)
            : NSColor(srgbRed: 0.70, green: 0.43, blue: 0.20, alpha: 0.14)
        tint.setFill()
        for row in metrics where row.overshoot != 0 {
            let start = toView(CGPoint(x: 0, y: row.position)).y
            let end = toView(CGPoint(x: 0, y: row.position + row.overshoot)).y
            guard start.isFinite && end.isFinite else { continue }
            let band = CGRect(x: min(zoneLeft, zoneRight), y: min(start, end),
                              width: abs(zoneRight - zoneLeft), height: abs(end - start)).intersection(bounds)
            if !band.isEmpty { band.fill() }
        }
        var drawn = Set<Double>()
        for row in metrics where drawn.insert(row.position).inserted {
            let y = row.position
            let color = row.type == "baseline" ? UI.metricLineStrong : UI.metricLine
            let alpha: CGFloat = row.type == "baseline" ? 0.55 : 0.75
            let titles = ["ascender": "Ascendente", "cap height": "Maiúsculas", "x-height": "Altura-x",
                          "baseline": "Linha de base", "descender": "Descendente"]
            let name = row.name.isEmpty ? (titles[row.type] ?? row.type) : row.name
            let label = (showMetricNames && !name.isEmpty ? name + "  " : "") + GlyphsFile.number(y)
            let vy = toView(CGPoint(x: 0, y: y)).y
            guard vy > -2, vy < bounds.height + 2 else { continue }
            let path = NSBezierPath()
            path.move(to: CGPoint(x: 0, y: vy))
            path.line(to: CGPoint(x: bounds.width, y: vy))
            color.withAlphaComponent(alpha).setStroke()
            path.lineWidth = 0.65
            path.stroke()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .regular),
                .foregroundColor: color.withAlphaComponent(0.8),
            ]
            let size = (label as NSString).size(withAttributes: attrs)
            (label as NSString).draw(at: CGPoint(x: bounds.width - size.width - 5,
                                                 y: vy + 2), withAttributes: attrs)
        }

        let glyphLeft = toView(CGPoint(x: 0, y: 0)).x
        let glyphRight = toView(CGPoint(x: layer.width, y: 0)).x
        for (x, strong) in [(glyphLeft, true), (glyphRight, false)] {
            guard x > -2, x < bounds.width + 2 else { continue }
            let path = NSBezierPath()
            path.move(to: CGPoint(x: x, y: 0))
            path.line(to: CGPoint(x: x, y: bounds.height))
            (strong ? UI.metricLineStrong.withAlphaComponent(0.55) : UI.metricLine).setStroke()
            path.lineWidth = 0.65
            path.stroke()
        }

        let midX = toView(CGPoint(x: layer.width / 2, y: 0)).x
        let mid = NSBezierPath()
        mid.move(to: CGPoint(x: midX, y: 0))
        mid.line(to: CGPoint(x: midX, y: bounds.height))
        UI.metricLine.withAlphaComponent(0.35).setStroke()
        mid.lineWidth = 0.7
        mid.stroke()

        let widthAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium),
            .foregroundColor: UI.metricLineStrong,
        ]
        let widthText = String(format: "%.0f", layer.width) as NSString
        let widthSize = widthText.size(withAttributes: widthAttrs)
        widthText.draw(at: CGPoint(x: glyphRight + 5, y: 4), withAttributes: widthAttrs)
        _ = widthSize
    }

    /// While editing the background the canvas darkens and the layer shows as
    /// a reference outline; with Show Background the background does.
    private func drawBackgroundReference() {
        let editingBackground = session.editingBackground
        if editingBackground {
            NSColor.black.withAlphaComponent(0.12).setFill()
            bounds.fill(using: .sourceOver)
        }
        guard editingBackground || showBackground,
              let front = session.currentForegroundLayer,
              let ctx = NSGraphicsContext.current?.cgContext else { return }
        let reference = editingBackground ? front : front.backgroundLayer
        let path = GlyphPathBuilder.path(for: reference, font: session.font, masterID: reference.layerId)
        guard !path.isEmpty else { return }
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)
        ctx.addPath(path)
        ctx.setStrokeColor(Tokens.rose.withAlphaComponent(0.75).cgColor)
        ctx.setLineWidth(1 / scale)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Paths and nodes that keep this layer from interpolating with the
    /// others of its glyph, marked in rose under the nodes.
    /// PostScript hints as bands across the glyph: horizontal hints from the
    /// left to the right edge, vertical ones from descender to ascender. Ghost
    /// hints are drawn lighter, with a line on their node.
    private func drawHints(layer: Layer, master: FontMaster?) {
        drawTrueTypeHints(layer)
        let hints = layer.postScriptHints
        guard !hints.isEmpty else { return }
        let m = metrics
        for (_, hint) in hints {
            guard let span = layer.hintSpan(hint) else { continue }
            let color = hint.horizontal ? Tokens.amber : Tokens.teal
            let rect: NSRect
            if hint.horizontal {
                let a = toView(CGPoint(x: min(0, layer.paths.flatMap(\.nodes).map(\.x).min() ?? 0), y: span.low))
                let b = toView(CGPoint(x: max(layer.width, layer.paths.flatMap(\.nodes).map(\.x).max() ?? 0), y: span.high))
                rect = NSRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
            } else {
                let a = toView(CGPoint(x: span.low, y: m.descender))
                let b = toView(CGPoint(x: span.high, y: m.ascender))
                rect = NSRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
            }
            color.withAlphaComponent(hint.kind == .stem ? 0.22 : 0.12).setFill()
            rect.fill()
            color.withAlphaComponent(0.7).setStroke()
            let edges = NSBezierPath()
            edges.lineWidth = 1
            if hint.kind == .stem {
                if hint.horizontal {
                    for y in [rect.minY, rect.maxY] { edges.move(to: CGPoint(x: rect.minX, y: y)); edges.line(to: CGPoint(x: rect.maxX, y: y)) }
                } else {
                    for x in [rect.minX, rect.maxX] { edges.move(to: CGPoint(x: x, y: rect.minY)); edges.line(to: CGPoint(x: x, y: rect.maxY)) }
                }
            } else {
                let y = hint.kind == .topGhost ? rect.maxY : rect.minY
                edges.move(to: CGPoint(x: rect.minX, y: y))
                edges.line(to: CGPoint(x: rect.maxX, y: y))
                edges.setLineDash([4, 3], count: 2, phase: 0)
            }
            edges.stroke()
        }
    }

    /// Guides across the view: the master's global ones and the layer's local
    /// ones (selected local guides thicker, locked ones dashed), names beside them.
    private func drawGuides(layer: Layer, master: FontMaster?) {
        let global = master?.guides ?? []
        let local = layer.guides
        guard !global.isEmpty || !local.isEmpty else { return }
        func draw(_ guide: Guide, color: NSColor, selected: Bool) {
            let r = guide.angle * .pi / 180
            let reach = 100_000.0
            let a = toView(CGPoint(x: guide.x - cos(r) * reach, y: guide.y - sin(r) * reach))
            let b = toView(CGPoint(x: guide.x + cos(r) * reach, y: guide.y + sin(r) * reach))
            let line = NSBezierPath()
            line.move(to: a)
            line.line(to: b)
            line.lineWidth = selected ? 2 : 1
            if guide.locked { line.setLineDash([5, 4], count: 2, phase: 0) }
            (selected ? NSColor.controlAccentColor : color).setStroke()
            line.stroke()
            if let name = guide.name, !name.isEmpty {
                let p = toView(CGPoint(x: guide.x, y: guide.y))
                (name as NSString).draw(at: CGPoint(x: p.x + 4, y: p.y + 3), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 9, weight: .medium), .foregroundColor: color,
                ])
            }
        }
        for guide in global { draw(guide, color: Tokens.rose.withAlphaComponent(0.55), selected: false) }
        for (i, guide) in local.enumerated() {
            draw(guide, color: Tokens.teal.withAlphaComponent(0.8), selected: session.selectedGuides.contains(i))
        }
    }

    /// Compare a moving segment or contour to its original position until mouse-up.
    private func drawDragOriginal() {
        let path: CGPath?
        if let gesture = resizeGesture, gesture.preview != nil {
            path = GlyphPathBuilder.path(for: gesture.layer, font: session.font, masterID: session.currentMasterID)
        } else {
            path = dragNeedsSnapshot ? nil : dragOriginal
        }
        guard let path, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)
        ctx.addPath(path)
        ctx.setStrokeColor(UI.canvasOutline.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(0.65 / scale)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawSnapLines() {
        guard snapLines.x != nil || snapLines.y != nil else { return }
        let lines = NSBezierPath()
        if let x = snapLines.x {
            let p = toView(CGPoint(x: x, y: 0)).x
            lines.move(to: CGPoint(x: p, y: bounds.minY))
            lines.line(to: CGPoint(x: p, y: bounds.maxY))
        }
        if let y = snapLines.y {
            let p = toView(CGPoint(x: 0, y: y)).y
            lines.move(to: CGPoint(x: bounds.minX, y: p))
            lines.line(to: CGPoint(x: bounds.maxX, y: p))
        }
        lines.lineWidth = 1
        lines.setLineDash([3, 3], count: 2, phase: 0)
        Tokens.amber.setStroke()
        lines.stroke()
    }

    /// The font's grid, once its lines are at least 8 points apart.
    private func drawGrid() {
        let step = session.font.gridStep
        guard step > 0, CGFloat(step) * scale >= 8 else { return }
        let a = toFont(CGPoint(x: bounds.minX, y: bounds.minY)), b = toFont(CGPoint(x: bounds.maxX, y: bounds.maxY))
        let (x0, x1) = (min(a.x, b.x), max(a.x, b.x)), (y0, y1) = (min(a.y, b.y), max(a.y, b.y))
        let lines = NSBezierPath()
        var x = (Double(x0) / step).rounded(.down) * step
        while x <= Double(x1) {
            let p = toView(CGPoint(x: x, y: 0)).x
            lines.move(to: CGPoint(x: p, y: bounds.minY))
            lines.line(to: CGPoint(x: p, y: bounds.maxY))
            x += step
        }
        var y = (Double(y0) / step).rounded(.down) * step
        while y <= Double(y1) {
            let p = toView(CGPoint(x: 0, y: y)).y
            lines.move(to: CGPoint(x: bounds.minX, y: p))
            lines.line(to: CGPoint(x: bounds.maxX, y: p))
            y += step
        }
        lines.lineWidth = 0.5
        UI.metricLine.withAlphaComponent(0.45).setStroke()
        lines.stroke()
    }

    /// One component of `layer` as an outline (in font units).
    func componentPath(_ layer: Layer, _ index: Int) -> CGPath? {
        guard layer.components.indices.contains(index) else { return nil }
        var single = Layer(layerId: layer.layerId, width: layer.width)
        single.components = [layer.components[index]]
        return GlyphPathBuilder.path(for: single, font: session.font, masterID: layer.layerId)
    }

    /// Each component's outline bounds (nil when it draws nothing).
    func componentBounds(_ layer: Layer) -> [(minX: Double, minY: Double, maxX: Double, maxY: Double)?] {
        layer.components.indices.map { i in
            guard let box = componentPath(layer, i)?.boundingBoxOfPath, !box.isNull, !box.isEmpty else { return nil }
            return (Double(box.minX), Double(box.minY), Double(box.maxX), Double(box.maxY))
        }
    }

    /// The topmost component whose filled outline holds `point` (font units).
    func hitComponent(at point: CGPoint) -> Int? {
        guard let layer = session.currentLayer else { return nil }
        return layer.components.indices.reversed().first { i in
            componentPath(layer, i)?.contains(point, using: .winding) == true
        }
    }

    /// Selected components: their outline in the accent color and their name.
    private func drawSelectedComponents(layer: Layer) {
        let selected = session.selectedComponents.filter(layer.components.indices.contains)
        guard !selected.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }
        for i in selected.sorted() {
            guard let path = componentPath(layer, i) else { continue }
            ctx.saveGState()
            ctx.translateBy(x: origin.x, y: origin.y)
            ctx.scaleBy(x: scale, y: scale)
            ctx.addPath(path)
            ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(2 / scale)
            ctx.strokePath()
            ctx.restoreGState()
            let box = path.boundingBoxOfPath
            let label = toView(CGPoint(x: box.minX, y: box.maxY))
            (layer.components[i].ref as NSString).draw(at: CGPoint(x: label.x, y: label.y + 4), withAttributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
                .foregroundColor: NSColor.controlAccentColor,
            ])
        }
    }

    private func drawCompatibilityMarks(glyph: Glyph, layer: Layer) {
        guard !session.editingBackground, glyph.layers.count > 1 else { return }
        let marks = session.font.compatibilityMarks(of: glyph.drawnLayersForComparison, layerID: layer.layerId)
        guard !marks.paths.isEmpty || !marks.nodes.isEmpty else { return }
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            ctx.translateBy(x: origin.x, y: origin.y)
            ctx.scaleBy(x: scale, y: scale)
            for i in marks.paths where layer.paths.indices.contains(i) {
                var single = Layer(layerId: layer.layerId, width: layer.width)
                single.paths = [layer.paths[i]]
                ctx.addPath(GlyphPathBuilder.path(for: single, font: session.font, masterID: layer.layerId))
            }
            ctx.setStrokeColor(Tokens.rose.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(5 / scale)
            ctx.setLineJoin(.round)
            ctx.strokePath()
            ctx.restoreGState()
        }
        Tokens.rose.setStroke()
        for mark in marks.nodes where layer.paths.indices.contains(mark.path)
            && layer.paths[mark.path].nodes.indices.contains(mark.node) {
            let node = layer.paths[mark.path].nodes[mark.node]
            let p = toView(CGPoint(x: node.x, y: node.y))
            let ring = NSBezierPath(ovalIn: NSRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18))
            ring.lineWidth = 2
            ring.stroke()
        }
    }

    private func drawOutline(layer: Layer, preview: Bool = false) {
        let master = layer.isPaintLayer ? session.currentMasterID : layer.layerId
        let path = GlyphPathBuilder.path(for: layer, font: session.font, masterID: master)
        guard preview || !path.isEmpty || layer.isPaintLayer, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)
        if preview || showFill {
            let ink = preview ? NSColor.textColor : UI.glyphFill
            var painted = false
            if !session.editingBackground, let glyph = session.currentGlyph {
                if layer.isPaintLayer {
                    painted = GlyphPathBuilder.drawPaints(for: glyph, layer: layer, font: session.font, masterID: master,
                                                         in: ctx, fallback: ink.cgColor)
                } else if preview, layer.layerId == session.currentMasterID {
                    painted = GlyphPathBuilder.drawColors(for: glyph, font: session.font, masterID: master,
                                                         paletteIndex: session.shownPalette, in: ctx, fallback: ink.cgColor)
                }
            }
            if !painted {
                let palette = session.editingBackground ? nil
                    : layer.colorPaletteIndex(formatVersion: session.font.sourceFormatVersion).flatMap(paletteColor)
                let color = palette ?? ink
                let fill = preview ? color : color.withAlphaComponent(palette == nil ? UI.glyphFillOpacity : 0.8)
                ctx.addPath(path)
                ctx.setFillColor(fill.cgColor)
                ctx.fillPath(using: .winding)
            }
        }
        if preview { return }
        ctx.addPath(path)
        ctx.setStrokeColor(UI.canvasOutline.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(0.8 / scale)
        ctx.setLineJoin(.round)
        ctx.strokePath()
    }

    private func drawAnchors(layer: Layer) {
        if let preview = accentPreview(layer: layer), let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            ctx.translateBy(x: origin.x, y: origin.y)
            ctx.scaleBy(x: scale, y: scale)
            ctx.addPath(preview)
            ctx.setFillColor(UI.canvasOutline.withAlphaComponent(0.33).cgColor)
            ctx.fillPath(using: .winding)
            ctx.restoreGState()
        }
        for (index, anchor) in layer.anchors.enumerated() {
            let p = toView(CGPoint(x: anchor.x, y: anchor.y))
            let selected = session.selectedAnchors.contains(index)
            let d: CGFloat = selected ? 8 : 6.5
            let diamond = NSBezierPath()
            diamond.move(to: CGPoint(x: p.x, y: p.y + d))
            diamond.line(to: CGPoint(x: p.x + d, y: p.y))
            diamond.line(to: CGPoint(x: p.x, y: p.y - d))
            diamond.line(to: CGPoint(x: p.x - d, y: p.y))
            diamond.close()
            UI.anchorColor.setFill()
            diamond.fill()
            (selected ? NSColor.controlAccentColor : NSColor.white.withAlphaComponent(0.8)).setStroke()
            diamond.lineWidth = selected ? 2 : 0.8
            diamond.stroke()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 8.5, weight: .medium),
                .foregroundColor: UI.anchorColor,
            ]
            (anchor.name as NSString).draw(at: CGPoint(x: p.x + 8, y: p.y - 4),
                                           withAttributes: attrs)
        }
    }

    private func drawMarquee() {
        guard let start = marqueeStart, let current = marqueeCurrent else { return }
        let rect = CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                          width: abs(current.x - start.x), height: abs(current.y - start.y))
        let path = lassoPath() ?? NSBezierPath(rect: rect)
        NSColor.controlAccentColor.withAlphaComponent(0.10).setFill()
        path.fill()
        NSColor.controlAccentColor.withAlphaComponent(0.6).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    private func drawHUD(glyph: Glyph, layer: Layer, master: FontMaster?) {
        var pills: [(String, NSColor)] = []
        pills.append((glyph.name, .labelColor))
        if tool == .plugin, let item = pluginTool.item { pills.append((item.title, .controlAccentColor)) }
        if session.editingBackground { pills.append(("Fundo", Tokens.rose)) }
        pills.append(("W \(Int(layer.width))", .secondaryLabelColor))
        if let master {
            pills.append(("↑ \(Int(master.ascender))  ↓ \(Int(master.descender))", .secondaryLabelColor))
        }
        if let ref = session.selection.first,
           layer.paths.indices.contains(ref.path),
           layer.paths[ref.path].nodes.indices.contains(ref.node) {
            let node = layer.paths[ref.path].nodes[ref.node]
            pills.append(("X \(Int(node.x))  Y \(Int(node.y))", .secondaryLabelColor))
        }
        pills.append(("\(Int(scale * 100))%", .tertiaryLabelColor))

        var x: CGFloat = 12
        let y: CGFloat = 12
        let limit = (superview as? EditContainerView)?.hudLimit ?? bounds.width
        for (text, color) in pills {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular),
                .foregroundColor: color,
            ]
            let size = (text as NSString).size(withAttributes: attrs)
            let width = size.width + 14
            if x + width > limit { break }
            let rect = NSRect(x: x, y: y, width: width, height: 21)
            let bg = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
            UI.contentBackground.withAlphaComponent(0.92).setFill()
            bg.fill()
            UI.hairline.withAlphaComponent(0.7).setStroke()
            bg.lineWidth = 0.6
            bg.stroke()
            (text as NSString).draw(at: NSPoint(x: x + 7, y: y + 5.5), withAttributes: attrs)
            x += width + 4
        }
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        clearStemHover()
        window?.makeFirstResponder(self)
        validateDrawingContext()
        hoveredGrip = nil
        let viewPoint = convert(event.locationInWindow, from: nil)
        let fontPoint = toFont(viewPoint)

        let command = event.modifierFlags.contains(.command)
        if spaceDown && command {
            zoom(by: event.modifierFlags.contains(.option) ? 0.8 : 1.25, around: viewPoint)
            return
        }
        // A temporary selection must not discard the pen's unfinished path.
        let mouseTool: Tool = command && tool != .text ? .select : tool
        if spaceDown || mouseTool == .hand {
            panLastPoint = viewPoint
            refreshCursor()
            return
        }
        if mouseTool == .zoom {
            zoom(by: event.modifierFlags.contains(.option) ? 0.8 : 1.25, around: viewPoint)
            return
        }

        if mouseTool.selectsNodes, event.modifierFlags.isDisjoint(with: [.control, .command]),
           beginResize(at: viewPoint) { return }
        let shapeTool = mouseTool == .rectangle || mouseTool == .ellipse
        let option = event.modifierFlags.contains(.option)
        let checkOutline = mouseTool.selectsNodes || (option && (shapeTool || (mouseTool == .pen && penPathIndex == nil)))
        let nodeHit = checkOutline ? hitNode(at: viewPoint) : nil
        let anchorHit = checkOutline ? hitAnchor(at: viewPoint, competingWith: nodeHit) : nil
        let segmentHit = checkOutline && nodeHit == nil && anchorHit == nil ? selectableSegment(at: fontPoint) : nil

        if option, event.modifierFlags.isDisjoint(with: [.command, .control]),
           let segment = segmentHit, session.currentLayer?.paths[segment.path].nodes[segment.end].type == .line {
            let orthogonal = event.modifierFlags.contains(.shift)
            let gridStep = session.font.gridStep
            if tool != .select { tool = .select }
            session.selection.removeAll()
            session.selectedComponents.removeAll()
            session.selectedAnchors.removeAll()
            session.selectedGuides.removeAll()
            session.mutateCurrentLayer {
                $0.convertLineToCurve(path: segment.path, endingAt: segment.end,
                                      orthogonal: orthogonal, gridStep: gridStep)
            }
            needsDisplay = true
            return
        }

        switch mouseTool {
        case .plugin:
            pluginTool.begin(in: self)
            shapeDrag = (fontPoint, fontPoint)
        case .rotate, .scale:
            beginTransform(at: fontPoint)
        case .eraser:
            eraserDown(fontPoint, option: option)
        case .pencil, .pixel, .annotation:
            beginSketch(fontPoint, clicks: event.clickCount)
        case .select, .allLayers, .lasso, .superTool, .instructor:
            // An overhanging outline can be inside a neighbouring glyph's cell.
            if event.clickCount == 2, nodeHit == nil, anchorHit == nil, segmentHit == nil,
               let position = linePosition(at: fontPoint), position != activeItemIndex(in: lineItems) {
                activate(position: position)
                return
            }
            // A plain double click changes just the join, never the incoming
            // segment type. Shift-double-click keeps whole-path selection.
            let doubleClick = event.clickCount >= 2 && event.clickCount.isMultiple(of: 2)
            if doubleClick, anchorHit == nil,
               event.modifierFlags.isDisjoint(with: [.shift, .option, .command, .control]),
               let hit = nodeHit, let node = session.currentLayer?.paths[hit.path].nodes[hit.node],
               node.type.isOnCurve {
                session.selectedComponents.removeAll()
                session.selectedAnchors.removeAll()
                session.selectedGuides.removeAll()
                session.selection = [hit]
                setSelectedNodesSmooth(!node.smooth)
                return
            }
            if doubleClick, anchorHit == nil,
               let path = nodeHit?.path ?? segmentHit?.path ?? hitPathInterior(at: fontPoint) {
                selectOutline(path: path, end: nil, flags: event.modifierFlags, dragFrom: fontPoint)
                return
            }
            if let anchor = anchorHit {
                if event.clickCount == 2 {
                    session.selectedAnchors = [anchor]
                    needsDisplay = true
                    onRenameAnchor?(anchor)
                    return
                }
                if event.modifierFlags.contains(.shift) {
                    if session.selectedAnchors.contains(anchor) {
                        session.selectedAnchors.remove(anchor)
                    } else {
                        session.selectedAnchors.insert(anchor)
                    }
                } else if !session.selectedAnchors.contains(anchor) {
                    session.selection.removeAll()
                    session.selectedComponents.removeAll()
                    session.selectedAnchors = [anchor]
                }
                dragLastPoint = fontPoint
                dragNeedsSnapshot = true
                needsDisplay = true
            } else if let hit = nodeHit {
                if let layer = session.currentLayer {
                    let n = layer.paths[hit.path].nodes[hit.node]
                    dragSnapNode = (hit, n.x, n.y)
                }
                if event.modifierFlags.contains(.shift) {
                    if session.selection.contains(hit) {
                        session.selection.remove(hit)
                    } else {
                        session.selection.insert(hit)
                    }
                } else if !session.selection.contains(hit) {
                    session.selection = [hit]
                }
                dragLastPoint = fontPoint
                dragNeedsSnapshot = true
                needsDisplay = true
            } else if let segment = segmentHit {
                selectOutline(path: segment.path, end: segment.end, flags: event.modifierFlags, dragFrom: fontPoint)
            } else if let guide = hitGuide(at: viewPoint) {
                // Local guides: click selects (⇧ adds), drag moves.
                if event.modifierFlags.contains(.shift) {
                    if session.selectedGuides.contains(guide) { session.selectedGuides.remove(guide) } else { session.selectedGuides.insert(guide) }
                } else if !session.selectedGuides.contains(guide) {
                    session.selection.removeAll()
                    session.selectedComponents.removeAll()
                    session.selectedAnchors.removeAll()
                    session.selectedGuides = [guide]
                }
                dragLastPoint = fontPoint
                dragNeedsSnapshot = true
                needsDisplay = true
            } else if let component = hitComponent(at: fontPoint) {
                // A click inside a component selects it (⇧ adds or takes it out).
                if event.modifierFlags.contains(.shift) {
                    if session.selectedComponents.contains(component) {
                        session.selectedComponents.remove(component)
                    } else {
                        session.selectedComponents.insert(component)
                    }
                } else if !session.selectedComponents.contains(component) {
                    session.selection.removeAll()
                    session.selectedAnchors.removeAll()
                    session.selectedComponents = [component]
                }
                dragLastPoint = fontPoint
                dragNeedsSnapshot = true
                needsDisplay = true
            } else {
                lassoPoints = mouseTool == .lasso ? [viewPoint] : []
                marqueeStart = viewPoint
                marqueeCurrent = viewPoint
                marqueeToggles = event.modifierFlags.contains(.shift)
                if !event.modifierFlags.contains(.shift) {
                    session.selection.removeAll()
                    session.selectedComponents.removeAll()
                    session.selectedAnchors.removeAll()
                    session.selectedGuides.removeAll()
                }
                needsDisplay = true
            }
        case .pen:
            if penPathIndex == nil, event.modifierFlags.isDisjoint(with: [.option, .shift]),
               let hit = hitNode(at: viewPoint), openContour(at: hit) { return }
            // Clicking on a segment (not drawing) adds a node there; ⇧ puts it on
            // the nearest extreme or inflection of that curve.
            if penPathIndex == nil, hitNode(at: viewPoint) == nil, let layer = session.currentLayer,
               let hit = hitSegment(at: fontPoint, tolerance: 4) {
                var t = hit.t
                if event.modifierFlags.contains(.shift),
                   let special = layer.paths[hit.path].specialParameters(segmentEnd: hit.end).min(by: { abs($0 - t) < abs($1 - t) }) {
                    t = special
                }
                if let inserted = layer.paths[hit.path].insertingNode(segmentEnd: hit.end, t: t) {
                    session.mutateCurrentLayer { $0.paths[hit.path] = inserted.path }
                    session.selection = [NodeRef(path: hit.path, node: inserted.node)]
                    needsDisplay = true
                    return
                }
            }
            // Clicking an end of an open path continues drawing it.
            if penPathIndex == nil, let hit = hitNode(at: viewPoint), var layer = session.currentLayer,
               !layer.paths[hit.path].closed, hit.node == 0 || hit.node == layer.paths[hit.path].nodes.count - 1,
               layer.paths[hit.path].nodes.count > 1 {
                session.pushUndoSnapshot()
                if hit.node == 0 {
                    layer.paths[hit.path] = layer.paths[hit.path].reversed()
                    session.storeCurrentLayer(layer)
                }
                penPathIndex = hit.path
                session.selection = [NodeRef(path: hit.path, node: layer.paths[hit.path].nodes.count - 1)]
                session.notifyChange()
                return
            }
            var point = fontPoint
            // ⇧: the new segment at a multiple of 45° from the last node.
            if event.modifierFlags.contains(.shift), let index = penPathIndex, let layer = session.currentLayer,
               layer.paths.indices.contains(index), let last = layer.paths[index].nodes.last {
                let dx = Double(point.x) - last.x, dy = Double(point.y) - last.y
                let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
                let along = max(0, dx * cos(angle) + dy * sin(angle))
                point = CGPoint(x: last.x + cos(angle) * along, y: last.y + sin(angle) * along)
            }
            addPenNode(at: point, offcurve: event.modifierFlags.contains(.option))
        case .text:
            // Double click edits the glyph under the pointer.
            if event.clickCount == 2, let position = linePosition(at: fontPoint) {
                activate(position: position)
                tool = .select
                escapeReturnsToText = true
            } else {
                placeCaret(at: fontPoint, extend: event.modifierFlags.contains(.shift))
                textDragging = true
            }
        case .knife, .rectangle, .ellipse, .measure:
            shapeConstrained = event.modifierFlags.contains(.shift)
            shapeDrag = (fontPoint, fontPoint)
        case .hand, .zoom:
            break
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let viewPoint = convert(event.locationInWindow, from: nil)
        let fontPoint = toFont(viewPoint)

        if panLastPoint != nil {
            let previous = panLastPoint!
            origin.x += viewPoint.x - previous.x
            origin.y += viewPoint.y - previous.y
            panLastPoint = viewPoint
            needsDisplay = true
            return
        }

        if resizeGesture != nil { return previewResize(at: viewPoint, flags: event.modifierFlags) }
        if eraserGesture != nil { return eraserDrag(fontPoint) }
        if sketch != nil { return dragSketch(fontPoint) }
        if transformGesture != nil {
            return previewTransform(at: fontPoint, constrained: event.modifierFlags.contains(.shift))
        }
        if marqueeStart != nil {
            marqueeCurrent = viewPoint
            if let last = lassoPoints.last, hypot(last.x - viewPoint.x, last.y - viewPoint.y) > 1 { lassoPoints.append(viewPoint) }
            needsDisplay = true
            return
        }
        if tool == .text, textDragging {
            placeCaret(at: fontPoint, extend: true)
            return
        }
        // Pen: dragging from the node just placed pulls out smooth handles.
        if tool == .pen, penDragging, let index = penPathIndex, var layer = session.currentLayer,
           layer.paths.indices.contains(index), let last = layer.paths[index].nodes.last {
            let p = CGPoint(x: session.font.snappedToGrid(Double(fontPoint.x)), y: session.font.snappedToGrid(Double(fontPoint.y)))
            guard hypot(Double(p.x) - last.x, Double(p.y) - last.y) >= 2 else { return }
            // ⌥: only the outgoing handle (the node stays a corner, the handles independent).
            if !event.modifierFlags.contains(.option) {
                layer.paths[index].penPullHandles(toX: Double(p.x), y: Double(p.y))
            }
            penOutgoing = p
            session.storeCurrentLayer(layer)
            session.selection = [NodeRef(path: index, node: layer.paths[index].nodes.count - 1)]
            session.notifyChange()
            return
        }
        if let drag = shapeDrag {
            shapeConstrained = event.modifierFlags.contains(.shift)
            shapeDrag = (drag.start, fontPoint)
            needsDisplay = true
            return
        }

        if let start = dragLastPoint {
            if dragNeedsSnapshot { dragApplied = .zero }
            // The whole drag from where it started, on the font's grid (⇧ keeps it
            // horizontal or vertical); each event applies what changed since the last.
            var total = CGPoint(x: fontPoint.x - start.x, y: fontPoint.y - start.y)
            if event.modifierFlags.contains(.shift) {
                if abs(total.x) > abs(total.y) { total.y = 0 } else { total.x = 0 }
            }
            total = CGPoint(x: session.font.snappedToGrid(Double(total.x)), y: session.font.snappedToGrid(Double(total.y)))
            // The node under the pointer snaps to metric lines and other nodes (4 pt).
            if let snapNode = dragSnapNode, session.font.snapsToObjects, session.selection.contains(snapNode.ref),
               let layer = session.currentLayer,
               let master = session.font.masters.first(where: { $0.id == session.currentMasterID }) {
                let moving = Set(session.selection.map { "\($0.path),\($0.node)" })
                let target = layer.snapped(x: snapNode.x + Double(total.x), y: snapNode.y + Double(total.y), moving: moving,
                                           metricsY: session.font.drawingMetrics(of: master).flatMap {
                                               $0.overshoot == 0 ? [$0.position] : [$0.position, $0.position + $0.overshoot]
                                           },
                                           tolerance: 4 / Double(scale), guides: layer.guides + master.guides)
                let free = (x: snapNode.x + Double(total.x), y: snapNode.y + Double(total.y))
                if !event.modifierFlags.contains(.shift) || total.x != 0 { total.x = CGFloat(target.x - snapNode.x) }
                if !event.modifierFlags.contains(.shift) || total.y != 0 { total.y = CGFloat(target.y - snapNode.y) }
                snapLines = (target.x != free.x ? target.x : nil, target.y != free.y ? target.y : nil)
            }
            let dx = Double(total.x - dragApplied.x), dy = Double(total.y - dragApplied.y)
            guard dx != 0 || dy != 0 else { return }
            if dragNeedsSnapshot {
                session.pushUndoSnapshot()
                dragNeedsSnapshot = false
                pendingSegmentSelection = nil
            }
            dragApplied = total
            guard var layer = session.currentLayer else { return }
            if dragOriginal == nil, let hit = dragSnapNode?.ref, session.selection == [hit],
               layer.paths.indices.contains(hit.path), layer.paths[hit.path].nodes.indices.contains(hit.node),
               layer.paths[hit.path].nodes[hit.node].type == .offcurve {
                dragOriginal = GlyphPathBuilder.path(for: layer, font: session.font, masterID: layer.layerId)
            }
            if let segment = segmentDrag {
                layer.dragCurveSegment(path: segment.path, end: segment.end, dx: dx, dy: dy,
                                       keepDirection: event.modifierFlags.contains(.option))
            } else if event.modifierFlags.contains(.option) && event.modifierFlags.contains(.control) {
                // ⌃⌥: nudge, the curves next to the moving nodes scale along.
                layer.nudgeNodes(session.selection.map { ($0.path, $0.node) }, dx: dx, dy: dy)
            } else if event.modifierFlags.contains(.option), !session.selection.isEmpty,
                      session.selection.allSatisfy({ ref in
                          layer.paths.indices.contains(ref.path) && layer.paths[ref.path].nodes.indices.contains(ref.node)
                              && layer.paths[ref.path].nodes[ref.node].type == .offcurve
                      }) {
                layer.nudgeHandlesKeepingDirection(session.selection.map { ($0.path, $0.node) }, dx: dx, dy: dy)
            } else {
                layer.moveNodes(session.selection.map { ($0.path, $0.node) }, dx: dx, dy: dy,
                                handles: !event.modifierFlags.contains(.option))
            }
            if tool == .allLayers {
                session.moveOtherLayers(dx: dx, dy: dy, flags: event.modifierFlags, segment: segmentDrag)
            }
            layer.moveComponents(session.selectedComponents, dx: dx, dy: dy)
            layer.moveAnchors(session.selectedAnchors, dx: dx, dy: dy)
            layer.moveGuides(session.selectedGuides, dx: dx, dy: dy)
            session.storeCurrentLayer(layer)
            session.notifyChange()
        }
    }

    override func mouseUp(with event: NSEvent) {
        if panLastPoint != nil {
            panLastPoint = nil
            refreshCursor()
            return
        }
        if resizeGesture != nil {
            let point = convert(event.locationInWindow, from: nil)
            finishResize(at: point, flags: event.modifierFlags)
            hoveredGrip = resizeHandle(at: point)?.grip
            refreshCursor()
            return
        }
        if eraserGesture != nil { return eraserUp(toFont(convert(event.locationInWindow, from: nil))) }
        if sketch != nil { return finishSketch(toFont(convert(event.locationInWindow, from: nil))) }
        if transformGesture != nil {
            let p = toFont(convert(event.locationInWindow, from: nil))
            return finishTransform(at: p, constrained: event.modifierFlags.contains(.shift))
        }
        textDragging = false
        penDragging = false
        if tool != .allLayers, !dragNeedsSnapshot, let drag = dragSnapNode, session.selection == [drag.ref],
           event.modifierFlags.isDisjoint(with: [.option, .control]) {
            joinDroppedEnd(drag.ref)
        }
        dragSnapNode = nil
        snapLines = (nil, nil)
        if let drag = shapeDrag {
            shapeDrag = nil
            // A click picks up the edge after drawing. A drag from that same
            // edge must still be able to draw another rectangle or ellipse.
            if tool == .rectangle || tool == .ellipse, drag.start == drag.end,
               event.modifierFlags.isDisjoint(with: [.option, .command, .control]),
               hitNode(at: toView(drag.start)) == nil, hitAnchor(at: toView(drag.start), competingWith: nil) == nil,
               let segment = selectableSegment(at: drag.start) {
                tool = .select
                selectOutline(path: segment.path, end: segment.end, flags: event.modifierFlags)
            } else if tool == .plugin {
                let end = toFont(convert(event.locationInWindow, from: nil))
                pluginTool.finish(in: self, from: drag.start, to: end, flags: event.modifierFlags)
            } else if tool != .measure {
                finishShape(from: drag.start, to: drag.end, constrained: event.modifierFlags.contains(.shift))
            }
            needsDisplay = true
            return
        }
        if let start = marqueeStart, let current = marqueeCurrent {
            let a = toFont(start)
            let b = toFont(current)
            let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                              width: abs(b.x - a.x), height: abs(b.y - a.y))
            let lasso = lassoPath()
            func contains(_ p: CGPoint) -> Bool { lasso?.contains(toView(p)) ?? rect.contains(p) }
            if let layer = session.currentLayer, lasso != nil || rect.width > 2 || rect.height > 2 {
                var picked = Set<NodeRef>()
                for (pi, path) in layer.paths.enumerated() {
                    for (ni, node) in path.nodes.enumerated() {
                        if showNodes, showHandles || node.type.isOnCurve, contains(CGPoint(x: node.x, y: node.y)) {
                            picked.insert(NodeRef(path: pi, node: ni))
                        }
                    }
                }
                // ⇧ while dragging the rectangle: what is inside flips (selected ones drop out).
                if marqueeToggles { session.selection.formSymmetricDifference(picked) } else { session.selection.formUnion(picked) }
                if lasso == nil {
                    session.selectedComponents.formUnion(Layer.components(
                        in: (Double(rect.minX), Double(rect.minY), Double(rect.maxX), Double(rect.maxY)),
                        bounds: componentBounds(layer)))
                }
                if showAnchors {
                    session.selectedAnchors.formUnion(layer.anchors.indices.filter {
                        contains(CGPoint(x: layer.anchors[$0].x, y: layer.anchors[$0].y))
                    })
                }
            }
        }
        lassoPoints.removeAll()
        marqueeStart = nil
        marqueeCurrent = nil
        if let pendingSegmentSelection {
            session.selection = pendingSegmentSelection.nodes
            session.selectedCurveEnd = pendingSegmentSelection.curveEnd
        }
        pendingSegmentSelection = nil
        dragLastPoint = nil
        segmentDrag = nil
        dragOriginal = nil
        needsDisplay = true
    }

    override func otherMouseDragged(with event: NSEvent) {
        let viewPoint = convert(event.locationInWindow, from: nil)
        if let previous = panLastPoint {
            origin.x += viewPoint.x - previous.x
            origin.y += viewPoint.y - previous.y
        }
        panLastPoint = viewPoint
        needsDisplay = true
    }

    override func otherMouseDown(with event: NSEvent) {
        panLastPoint = convert(event.locationInWindow, from: nil)
    }

    override func otherMouseUp(with event: NSEvent) {
        panLastPoint = nil
    }

    override func magnify(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        zoom(by: 1 + event.magnification, around: point)
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.option) {
            let point = convert(event.locationInWindow, from: nil)
            zoom(by: exp(-event.scrollingDeltaY * 0.01), around: point)
        } else {
            origin.x += event.scrollingDeltaX
            origin.y -= event.scrollingDeltaY
            needsDisplay = true
        }
    }

    /// The unlocked local guide under `viewPoint` (within 4 points).
    private func hitGuide(at viewPoint: CGPoint) -> Int? {
        guard showGuides, let layer = session.currentLayer else { return nil }
        let p = toFont(viewPoint)
        return layer.guides.indices.filter { !layer.guides[$0].locked }
            .map { ($0, layer.guides[$0].distance(toX: Double(p.x), y: Double(p.y)) * Double(scale)) }
            .filter { $0.1 <= 4 }.min { $0.1 < $1.1 }?.0
    }

    /// The path whose filled outline holds `point` (font units): the smallest
    /// one when several do (a counter before its outer shape).
    private func hitPathInterior(at point: CGPoint) -> Int? {
        guard let layer = session.currentLayer else { return nil }
        return layer.paths.indices.compactMap { i -> (Int, CGFloat)? in
            guard layer.paths[i].closed else { return nil }
            var single = Layer(layerId: layer.layerId, width: layer.width)
            single.paths = [layer.paths[i]]
            let cg = GlyphPathBuilder.path(for: single, font: session.font, masterID: layer.layerId)
            guard cg.contains(point, using: .winding) else { return nil }
            let box = cg.boundingBoxOfPath
            return (i, box.width * box.height)
        }.min { $0.1 < $1.1 }?.0
    }

    /// Measure on either side of the stroke in screen points, independently
    /// of zoom, winding direction, the fill and whether the contour is closed.
    func hitSegment(at point: CGPoint, tolerance: CGFloat = 5) -> (path: Int, end: Int, t: Double)? {
        guard let layer = session.currentLayer else { return nil }
        var best: (Int, Int, Double)?
        var radius = tolerance / scale
        for (index, path) in layer.paths.enumerated() where path.nodes.count >= 2 {
            guard let hit = path.nearestSegmentPoint(toX: point.x, y: point.y),
                  hit.distance <= radius else { continue }
            radius = hit.distance
            best = (index, hit.end, hit.t)
        }
        return best
    }

    /// A straight edge moves by its two ends. A cubic still moves by its
    /// controls. Passing no end selects every node of just the hit contour.
    private func selectOutline(path index: Int, end: Int?, flags: NSEvent.ModifierFlags, dragFrom: CGPoint? = nil) {
        guard let layer = session.currentLayer, layer.paths.indices.contains(index) else { return }
        let path = layer.paths[index]
        func ref(_ i: Int) -> NodeRef { NodeRef(path: index, node: i) }
        let refs: Set<NodeRef>
        var curve = false
        if let end, let span = path.quadraticSpan(endingAt: end) {
            refs = Set(span.map(ref))
        } else if let end {
            let count = path.nodes.count
            curve = path.nodes[end].type == .curve
            let previous = (end + count - 1) % count
            refs = [ref(previous), ref(curve ? (previous + count - 1) % count : end)]
        } else {
            refs = Set(path.nodes.indices.map(ref))
        }

        session.selectedComponents.removeAll()
        session.selectedAnchors.removeAll()
        session.selectedGuides.removeAll()
        pendingSegmentSelection = nil
        segmentDrag = nil
        let curveEnd = curve ? end.map(ref) : nil
        if flags.contains(.shift) {
            if end != nil && refs.isSubset(of: session.selection) {
                session.selection.subtract(refs)
                needsDisplay = true
                return
            }
            session.selection.formUnion(refs)
        } else if dragFrom != nil, end != nil, !flags.contains(.option), session.selection.isStrictSuperset(of: refs) {
            pendingSegmentSelection = (refs, curveEnd)
        } else {
            session.selection = refs
        }
        if session.selection == refs { session.selectedCurveEnd = curveEnd }
        needsDisplay = true
        guard let dragFrom else { return }
        if curve, let end, session.selection == refs { segmentDrag = (index, end) }
        dragOriginal = GlyphPathBuilder.path(for: path)
        dragLastPoint = dragFrom
        dragNeedsSnapshot = true
    }

    /// Tab stays within the selected element type. With no single point
    /// selected, retain the whole-path navigation used by previous versions.
    func selectAdjacentElement(forward: Bool) {
        guard let layer = session.currentLayer else { return }
        func next(_ i: Int, _ count: Int) -> Int { (i + (forward ? 1 : count - 1)) % count }
        if let r = session.selection.first, session.selection.count == 1,
           layer.paths.indices.contains(r.path), layer.paths[r.path].nodes.indices.contains(r.node) {
            session.selection = [NodeRef(path: r.path, node: next(r.node, layer.paths[r.path].nodes.count))]
        } else if let a = session.selectedAnchors.first, session.selectedAnchors.count == 1, layer.anchors.indices.contains(a) {
            session.selectedAnchors = [next(a, layer.anchors.count)]
        } else if let c = session.selectedComponents.first, session.selectedComponents.count == 1, layer.components.indices.contains(c) {
            session.selectedComponents = [next(c, layer.components.count)]
        } else if let g = session.selectedGuides.first, session.selectedGuides.count == 1, layer.guides.indices.contains(g) {
            session.selectedGuides = [next(g, layer.guides.count)]
        } else {
            return selectNextPath(forward: forward)
        }
        needsDisplay = true
    }

    /// Cycle whole paths when there is no single point to follow.
    func selectNextPath(forward: Bool) {
        guard let layer = session.currentLayer, !layer.paths.isEmpty else { return NSSound.beep() }
        let current = forward ? session.selection.map(\.path).max() : session.selection.map(\.path).min()
        let n = layer.paths.count
        let next = current.map { ((forward ? $0 + 1 : $0 - 1) % n + n) % n } ?? (forward ? 0 : n - 1)
        session.selectedComponents.removeAll()
        session.selectedAnchors.removeAll()
        session.selectedGuides.removeAll()
        session.selection = Set(layer.paths[next].nodes.indices.map { NodeRef(path: next, node: $0) })
        needsDisplay = true
    }

    /// At low zoom a node and a nearby anchor can share a hit area. Prefer
    /// the closest center, retaining anchor priority at an exact overlap.
    private func hitAnchor(at viewPoint: CGPoint, competingWith hit: NodeRef?) -> Int? {
        guard showAnchors, let layer = session.currentLayer else { return nil }
        var radius: CGFloat = 8
        if let hit {
            let node = layer.paths[hit.path].nodes[hit.node]
            let p = toView(CGPoint(x: node.x, y: node.y))
            radius = min(radius, hypot(p.x - viewPoint.x, p.y - viewPoint.y))
        }
        return layer.anchors.indices.map { i -> (Int, CGFloat) in
            let p = toView(CGPoint(x: layer.anchors[i].x, y: layer.anchors[i].y))
            return (i, hypot(p.x - viewPoint.x, p.y - viewPoint.y))
        }.filter { $0.1 <= radius }.min { $0.1 < $1.1 }?.0
    }

    func hitNode(at viewPoint: CGPoint) -> NodeRef? {
        guard showNodes || tool == .pen, let layer = session.currentLayer else { return nil }
        var best: (NodeRef, CGFloat)?
        for (pi, path) in layer.paths.enumerated() {
            for (ni, node) in path.nodes.enumerated() {
                if !showHandles && !node.type.isOnCurve && tool != .pen { continue }
                let p = toView(CGPoint(x: node.x, y: node.y))
                let distance = hypot(p.x - viewPoint.x, p.y - viewPoint.y)
                if distance <= 9, best == nil || distance < best!.1 {
                    best = (NodeRef(path: pi, node: ni), distance)
                }
            }
        }
        return best?.0
    }

    private func addPenNode(at rawPoint: CGPoint, offcurve: Bool) {
        guard var layer = session.currentLayer else { return }
        let point = CGPoint(x: session.font.snappedToGrid(Double(rawPoint.x)), y: session.font.snappedToGrid(Double(rawPoint.y)))
        session.pushUndoSnapshot()

        if let index = penPathIndex, layer.paths.indices.contains(index) {
            let path = layer.paths[index]
            if let first = path.nodes.first {
                let firstView = toView(CGPoint(x: first.x, y: first.y))
                let currentView = toView(point)
                if path.nodes.count >= 2, hypot(firstView.x - currentView.x, firstView.y - currentView.y) <= 10 {
                    layer.paths[index].penClose(outgoing: penOutgoing.map { (Double($0.x), Double($0.y)) })
                    penOutgoing = nil
                    penPathIndex = nil
                    session.storeCurrentLayer(layer)
                    session.selection.removeAll()
                    session.notifyChange()
                    return
                }
            }
            if offcurve {
                layer.paths[index].nodes.append(Node(x: point.x, y: point.y, type: .offcurve))
            } else {
                // After a drag, the new segment is a curve from the pulled handle.
                layer.paths[index].penAppend(x: point.x, y: point.y,
                                             outgoing: penOutgoing.map { (Double($0.x), Double($0.y)) })
            }
            penOutgoing = nil
            penDragging = !offcurve
            session.storeCurrentLayer(layer)
            session.selection = [NodeRef(path: index, node: layer.paths[index].nodes.count - 1)]
            session.notifyChange()
            return
        }

        var path = OutlinePath(closed: false)
        path.nodes = [Node(x: point.x, y: point.y, type: .line)]
        layer.shapeOrder = layer.validShapeOrder.map { $0 + "P" }
        layer.paths.append(path)
        let index = layer.paths.count - 1
        penPathIndex = index
        penOutgoing = nil
        penDragging = true
        session.storeCurrentLayer(layer)
        session.selection = [NodeRef(path: index, node: 0)]
        session.notifyChange()
    }

    // MARK: - Keyboard

    override func flagsChanged(with event: NSEvent) {
        if let resizeGesture { previewResize(at: resizeGesture.point, flags: event.modifierFlags) }
        if shapeDrag != nil, tool == .ellipse || tool == .rectangle {
            shapeConstrained = event.modifierFlags.contains(.shift)
            needsDisplay = true
        }
        commandDown = event.modifierFlags.contains(.command)
        refreshCursor()
        super.flagsChanged(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, tool == .text, applyTextAdjustment(event) { return true }
        if window?.firstResponder === self, tool != .text, let action = canvasAction(for: event) {
            runCanvasAction(action)
            return true
        }
        // AppKit normally consumes Command-arrows before keyDown.
        if window?.firstResponder === self, (123...126).contains(event.keyCode),
           !event.modifierFlags.isDisjoint(with: [.command, .control]) {
            keyDown(with: event)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        validateDrawingContext()
        if tool == .text {
            return textToolKeyDown(event)
        }
        if event.keyCode == 49 {
            guard !spaceDown, !event.isARepeat else { return }
            spaceDown = true
            refreshCursor()
            return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let shift = flags.contains(.shift)
        if let action = canvasAction(for: event) { return runCanvasAction(action) }

        switch event.keyCode {
        case 51, 117:
            guard flags.isDisjoint(with: [.command, .control]) else { return super.keyDown(with: event) }
            if tool == .annotation, deleteAnnotation() { return }
            if flags.contains(.option), eraseSelectedSegments() { return }
            session.deleteSelection()
        case 123, 124, 125, 126:
            // The font's steps: plain, ⇧, ⌘ (also accept the old ⇧⌘).
            let increments = session.font.keyboardIncrements
            let step = flags.contains(.command) ? increments.huge : (shift ? increments.big : increments.normal)
            let (dx, dy): (Double, Double) = [123: (-step, 0), 124: (step, 0), 125: (0, -step), 126: (0, step)][event.keyCode]!
            if tool == .allLayers, !session.editingBackground, !session.selection.isEmpty || !session.selectedComponents.isEmpty || !session.selectedAnchors.isEmpty {
                session.pushUndoSnapshot()
                session.moveOtherLayers(dx: dx, dy: dy, flags: flags, includeCurrent: true)
                session.notifyChange()
                return
            }
            // ⌃⌥: nudge (adjacent curves scale along).
            if flags.contains(.option) && flags.contains(.control) {
                session.nudgeSelection(dx: dx, dy: dy, scalingCurves: true)
            } else if flags.contains(.option), let layer = session.currentLayer, !session.selection.isEmpty,
               session.selection.allSatisfy({ layer.paths.indices.contains($0.path)
                   && layer.paths[$0.path].nodes.indices.contains($0.node)
                   && layer.paths[$0.path].nodes[$0.node].type == .offcurve }) {
                session.nudgeHandlesKeepingDirection(dx: dx, dy: dy)
            } else {
                session.nudgeSelection(dx: dx, dy: dy, handles: !flags.contains(.option))
            }
        case 53:
            if resizeGesture != nil {
                cancelResize()
                hoveredGrip = nil
                refreshCursor()
                return
            }
            if eraserGesture != nil || sketch != nil || marqueeStart != nil || shapeDrag != nil {
                cancelDrawing()
                return
            }
            if tool == .plugin { tool = .select; return }
            if transformGesture != nil { transformGesture = nil; needsDisplay = true; return }
            if escapeReturnsToText, tool == .select, session.selection.isEmpty, session.selectedComponents.isEmpty,
               session.selectedAnchors.isEmpty, session.selectedGuides.isEmpty,
               penPathIndex == nil {
                tool = .text
                return
            }
            penPathIndex = nil
            session.selection.removeAll()
            session.selectedComponents.removeAll()
            session.selectedAnchors.removeAll()
            session.selectedGuides.removeAll()
            needsDisplay = true
        default: super.keyDown(with: event)
        }
    }

    private func canvasAction(for event: NSEvent) -> CanvasCommand? {
        let key = ShortcutKey(event)
        return (shortcutBindings?.canvas ?? CanvasCommand.original)[key]
    }

    private func runCanvasAction(_ action: CanvasCommand) {
        switch action {
        case .knife: tool = .knife
        case .select: tool = preferredTool(.select)
        case .alternateSelection: cycleTool(.select)
        case .eraser: tool = preferredTool(.eraser)
        case .alternateCutter: cycleTool(.eraser)
        case .pencil: tool = .pencil
        case .pixel: tool = .pixel
        case .alternatePencil, .alternatePixel: cycleTool(.pencil)
        case .annotation: tool = .annotation
        case .superTool: tool = .superTool
        case .instructor: tool = .instructor
        case .pen: tool = .pen
        case .rotate: tool = .rotate
        case .scale: tool = .scale
        case .hand: tool = .hand
        case .zoom: tool = .zoom
        case .measure: tool = .measure
        case .text: tool = .text
        case .line: session.setNodeType(.line)
        case .curve: session.setNodeType(.curve)
        case .quadratic: session.setNodeType(.qcurve)
        case .offcurve: session.setNodeType(.offcurve)
        case .shape: tool = preferredTool(.rectangle)
        case .alternateShape: cycleTool(.rectangle)
        case .previousGlyph, .nextGlyph, .previousVisible, .nextVisible:
            stepGlyph(forward: action == .nextGlyph || action == .nextVisible,
                      visibleOnly: action == .previousVisible || action == .nextVisible)
        case .next, .previous: selectAdjacentElement(forward: action == .next)
        case .smooth:
            guard let ref = session.selection.first, session.selection.count == 1,
                  let layer = session.currentLayer, layer.paths.indices.contains(ref.path),
                  layer.paths[ref.path].nodes.indices.contains(ref.node) else { return }
            let node = layer.paths[ref.path].nodes[ref.node]
            if node.type.isOnCurve { setSelectedNodesSmooth(!node.smooth) }
        case .renameAnchor:
            guard let i = session.selectedAnchors.first, session.selectedAnchors.count == 1,
                  session.currentLayer?.anchors.indices.contains(i) == true else { return NSSound.beep() }
            onRenameAnchor?(i)
        case .lockGuide, .globalGuide:
            guard let i = session.selectedGuides.first, session.selectedGuides.count == 1,
                  session.currentLayer?.guides.indices.contains(i) == true else { return NSSound.beep() }
            let item = NSMenuItem()
            item.tag = i
            if action == .lockGuide { toggleGuideLock(item) } else { makeGuideGlobalItem(item) }
        case .openComponent, .alignComponent, .flipCornerX, .flipCornerY, .scaleCorner:
            guard let controller = window?.windowController as? MainWindowController else { return }
            switch action {
            case .openComponent: controller.openComponentBaseAction(nil)
            case .alignComponent: controller.toggleComponentAlignmentAction(nil)
            case .flipCornerX: controller.flipCornerHorizontallyAction(nil)
            case .flipCornerY: controller.flipCornerVerticallyAction(nil)
            default: controller.cornerScaleAction(nil)
            }
        case .fit1, .fit2, .fit3, .fit4, .fit5, .fit6, .fit7, .fit8:
            if let digit = Int(action.rawValue.suffix(1)) { onFitStep?(digit - 1) }
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            endSpacePreview()
            return
        }
        super.keyUp(with: event)
    }

    private func endSpacePreview() {
        guard spaceDown else { return }
        spaceDown = false
        refreshCursor()
    }

    // A key-up can go to a sheet or another application.
    @objc private func cancelPan(_ notification: Notification? = nil) {
        clearStemHover()
        commandDown = false
        cancelResize()
        hoveredGrip = nil
        guard spaceDown || panLastPoint != nil else { return }
        panLastPoint = nil
        spaceDown = false
        window?.invalidateCursorRects(for: self)
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        cancelPan()
        return true
    }

    private func refreshCursor() {
        window?.invalidateCursorRects(for: self)
        editorCursor.set()
    }

    private var editorCursor: NSCursor {
        if panLastPoint != nil { return .closedHand }
        if commandDown && tool != .text { return spaceDown ? .crosshair : .arrow }
        if spaceDown { return .openHand }
        if let grip = resizeGesture?.grip ?? hoveredGrip { return ResizeFrame.cursor(grip) }
        switch tool {
        case .pen, .knife, .eraser, .pencil, .zoom: return DrawingCursor.cursor(for: tool)
        case .rectangle, .ellipse, .measure, .rotate, .scale, .plugin, .pixel, .annotation: return .crosshair
        case .hand: return .openHand
        case .select, .allLayers, .lasso, .superTool, .instructor: return .arrow
        case .text: return .iBeam
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: editorCursor)
    }
}

extension EditorView {
    /// Use the same corners for the outline preview and the committed shape.
    /// The horizontal span determines the side. Vertical motion chooses the quadrant.
    private func shapeCorners(from start: CGPoint, to end: CGPoint, constrained: Bool) -> (start: CGPoint, end: CGPoint) {
        guard tool == .rectangle || tool == .ellipse else { return (start, end) }
        func snapped(_ p: CGPoint) -> CGPoint {
            CGPoint(x: session.font.snappedToGrid(p.x), y: session.font.snappedToGrid(p.y))
        }
        let a = snapped(start)
        var b = snapped(end)
        if constrained {
            let side = abs(b.x - a.x)
            b.y = a.y + (end.y < start.y ? -side : side)
        }
        return (a, b)
    }

    func finishShape(from start: CGPoint, to end: CGPoint, constrained: Bool = false) {
        let (a, b) = shapeCorners(from: start, to: end, constrained: constrained)
        guard hypot(b.x - a.x, b.y - a.y) > 2 else { return }
        guard tool == .knife || (a.x != b.x && a.y != b.y) else { return }
        guard var layer = session.currentLayer else { return }
        if tool == .knife {
            guard layer.cut(from: CGPointLike(x: a.x, y: a.y), to: CGPointLike(x: b.x, y: b.y)) > 0 else { return }
        } else {
            layer.shapeOrder = layer.validShapeOrder.map { $0 + "P" }
            layer.paths.append(tool == .ellipse
                ? .ellipse(x0: a.x, y0: a.y, x1: b.x, y1: b.y)
                : .rectangle(x0: a.x, y0: a.y, x1: b.x, y1: b.y))
        }
        session.selection.removeAll()
        session.mutateCurrentLayer { $0 = layer }
    }
}
