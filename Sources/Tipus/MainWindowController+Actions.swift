import AppKit
import UniformTypeIdentifiers
import TipusCore

extension MainWindowController {

    // MARK: - Toolbar actions

    func activateTool(_ tool: EditorView.Tool) {
        if mode != .edit {
            guard session.font.glyphs.indices.contains(session.currentGlyphIndex) else { return }
            openGlyphInEditor(session.currentGlyphIndex)
        }
        editor.tool = tool
        updateToolButtons()
        window?.makeFirstResponder(editor)
    }

    @objc func selectToolAction(_ sender: Any?) { activateTool(.select) }
    @objc func penToolAction(_ sender: Any?) { activateTool(.pen) }
    @objc func handToolAction(_ sender: Any?) { activateTool(.hand) }
    @objc func zoomToolAction(_ sender: Any?) { activateTool(.zoom) }

    @objc func undoEdit(_ sender: Any?) {
        session.undo()
    }

    @objc func redoEdit(_ sender: Any?) {
        session.redo()
    }

    @objc func deleteSelection(_ sender: Any?) {
        if let field = (NSApp.keyWindow ?? window)?.firstResponder as? NSTextView { return field.deleteToBeginningOfLine(sender) }
        if let key = NSApp.keyWindow, key !== window { return }
        if mode == .font { return deleteGlyph(sender) }
        if editor.tool == .text { return }
        if editor.tool == .annotation, editor.deleteAnnotation() { return }
        session.deleteSelection()
    }

    @objc func selectAllNodes(_ sender: Any?) {
        if let text = NSApp.keyWindow?.firstResponder as? NSTextView {
            return text.selectAll(sender)
        }
        if mode == .font { return overview.selectAllVisible() }
        if editor.tool == .text, !editContainer.isHidden { return editor.selectAllText() }
        guard let layer = session.currentLayer else { return }
        var selection = Set<NodeRef>()
        for (pi, path) in layer.paths.enumerated() {
            for ni in path.nodes.indices {
                selection.insert(NodeRef(path: pi, node: ni))
            }
        }
        let pathsOnly = mode == .edit && !selection.isEmpty
            && session.selection != selection
        session.selection = selection
        session.selectedComponents = pathsOnly ? [] : Set(layer.components.indices)
        session.selectedAnchors = pathsOnly ? [] : Set(layer.anchors.indices)
        session.selectedGuides.removeAll()
        editor.needsDisplay = true
    }

    /// Editar → Inverter seleção: the nodes, components and anchors not
    /// selected become the selection.
    @objc func invertSelectionAction(_ sender: Any?) {
        if mode == .font {
            let indices = overview.glyphIndicesInDisplayOrder
            let inverted = Set(indices).subtracting(overview.selectedGlyphs)
            return overview.setSelection(inverted, primary: indices.first(where: inverted.contains))
        }
        guard let layer = session.currentLayer else { return }
        var all = Set<NodeRef>()
        for (pi, path) in layer.paths.enumerated() { for ni in path.nodes.indices { all.insert(NodeRef(path: pi, node: ni)) } }
        session.selection = all.subtracting(session.selection)
        session.selectedComponents = Set(layer.components.indices).subtracting(session.selectedComponents)
        session.selectedAnchors = Set(layer.anchors.indices).subtracting(session.selectedAnchors)
        session.selectedGuides.removeAll()
        editor.needsDisplay = true
    }

    @objc func deselectAllNodes(_ sender: Any?) {
        if mode == .font { return overview.setSelection([], primary: nil) }
        session.selection.removeAll()
        session.selectedComponents.removeAll()
        session.selectedAnchors.removeAll()
        session.selectedGuides.removeAll()
        editor.needsDisplay = true
    }

    @objc func setLineAction(_ sender: Any?) { session.setNodeType(.line) }
    @objc func setCurveAction(_ sender: Any?) { session.setNodeType(.curve) }
    @objc func setQCurveAction(_ sender: Any?) { session.setNodeType(.qcurve) }
    @objc func setOffcurveAction(_ sender: Any?) { session.setNodeType(.offcurve) }

    @objc func zoomInAction(_ sender: Any?) {
        ensureEditorVisible()
        editor.zoom(by: 1.25)
    }

    @objc func zoomOutAction(_ sender: Any?) {
        ensureEditorVisible()
        editor.zoom(by: 0.8)
    }

    @objc func zoomFitAction(_ sender: Any?) {
        guard mode == .edit else { return }
        editor.fitToView()
    }

    @objc func toggleMetrics(_ sender: Any?) {
        editor.showMetrics.toggle()
        metricsButton.active = editor.showMetrics
    }

    func ensureEditorVisible() {
        if mode != .edit, session.font.glyphs.indices.contains(session.currentGlyphIndex) {
            openGlyphInEditor(session.currentGlyphIndex)
        }
    }

    @objc func toggleSidebarAction(_ sender: Any?) {
        sidebarVisible.toggle()
        sidebar.isHidden = !sidebarVisible
        sidebarSeparator.isHidden = !sidebarVisible
        sidebarWidth.constant = sidebarVisible ? UI.sidebarWidth : 0
        sidebarSeparatorWidth.constant = sidebarVisible ? 1 : 0
        sidebarToggle.active = sidebarVisible
        animateLayout()
    }

    @objc func toggleInspectorAction(_ sender: Any?) {
        inspectorVisible.toggle()
        inspector.isHidden = !inspectorVisible
        inspectorSeparator.isHidden = !inspectorVisible
        inspectorWidth.constant = inspectorVisible ? UI.inspectorWidth : 0
        inspectorSeparatorWidth.constant = inspectorVisible ? 1 : 0
        inspectorToggle.active = inspectorVisible
        animateLayout()
    }

    func animateLayout() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.allowsImplicitAnimation = true
            rootView.layoutSubtreeIfNeeded()
        }
    }

    @objc func toggleViewModeAction(_ sender: Any?) {
        fontViewMode = fontViewMode == .grid ? .list : .grid
        viewModeControl.selectedSegment = fontViewMode == .grid ? 0 : 1
        if mode == .font { refreshOverview() }
    }

    @objc func showFontViewAction(_ sender: Any?) { switchToFontView() }
    @objc func showEditViewAction(_ sender: Any?) { switchToEditView() }

    // MARK: - Glyph actions

    /// Glifo → Duplicar glifo: a copy ("name.001") right after the glyph,
    /// which becomes the current one (in the edit view, in its own tab).
    @objc func duplicateGlyphAction(_ sender: Any?) {
        guard session.font.glyphs.indices.contains(session.currentGlyphIndex) else { return NSSound.beep() }
        if mode == .font { return duplicateGridGlyphs() }
        var copy = 0
        let index = session.currentGlyphIndex
        session.mutate { copy = $0.duplicateGlyph(at: index) }
        if mode == .edit {
            openGlyphInEditor(copy)
        } else {
            session.selectGlyph(index: copy)
            refreshLists()
        }
    }

    @objc func deleteGlyph(_ sender: Any?) {
        guard session.font.glyphs.indices.contains(session.currentGlyphIndex) else { return }
        let indices = mode == .font ? overview.selectedGlyphs : [session.currentGlyphIndex]
        guard !indices.isEmpty else { return }
        let glyph = session.font.glyphs[indices[0]]
        let alert = NSAlert()
        alert.messageText = indices.count == 1 ? "Excluir “\(glyph.name)”?" : "Excluir \(indices.count) glifos?"
        alert.informativeText = "Esta ação pode ser desfeita."
        alert.addButton(withTitle: "Excluir")
        alert.addButton(withTitle: "Cancelar")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        removeGlyphs(at: indices)
    }

    func removeGlyphs(at indices: [Int]) {
        guard let index = indices.min(), indices.allSatisfy(session.font.glyphs.indices.contains) else { return }
        let names = Set(indices.map { session.font.glyphs[$0].name })
        session.mutate { font in
            for i in Set(indices).sorted(by: >) { font.glyphs.remove(at: i) }
        }
        openedGlyphIndex = nil
        editTexts.removeAll { $0.hasPrefix("/") && names.contains(String($0.dropFirst())) }
        selectedEditText = nil
        mode = .font
        overview.isHidden = false
        editContainer.isHidden = true
        viewModeControl.isHidden = false
        if session.font.glyphs.isEmpty {
            session.currentGlyphIndex = 0
        } else {
            session.selectGlyph(index: min(index, session.font.glyphs.count - 1))
        }
        rebuildTabs()
        refreshLists()
    }

    // MARK: - Transformations

    var transformationReference: CGPoint? {
        let master = session.font.masters.first { $0.id == session.currentMasterID }
        return inspector.originPicker.referencePoint(master: master, width: session.currentLayer?.width ?? 0)
    }

    func transformationOrigin() -> (Double, Double) {
        if let point = transformationReference { return (point.x, point.y) }
        guard let layer = session.currentLayer else { return (0, 0) }
        let origin = inspector.originPicker.origin
        if let box = selectionBox() { return box.point(at: origin) }
        if let bounds = session.font.outlineBounds(of: layer) {
            let box = SelectionBox(minX: bounds.minX, minY: bounds.minY, maxX: bounds.maxX, maxY: bounds.maxY)
            return box.point(at: origin)
        }
        if let box = SelectionBox.around(points: layer.anchors.map { ($0.x, $0.y) }) {
            return box.point(at: origin)
        }
        return (layer.width / 2, 0)
    }

    func flipCurrentLayer(horizontal: Bool) {
        let pivot = transformationOrigin()
        if horizontal {
            applyPointTransform { x, y in (2 * pivot.0 - x, y) }
        } else {
            applyPointTransform { x, y in (x, 2 * pivot.1 - y) }
        }
    }

    func rotateCurrentLayer(clockwise: Bool) {
        let pivot = transformationOrigin()
        applyPointTransform { x, y in
            let dx = x - pivot.0
            let dy = y - pivot.1
            return clockwise
                ? (pivot.0 + dy, pivot.1 - dx)
                : (pivot.0 - dy, pivot.1 + dx)
        }
    }

    func applyPaletteAction(_ action: TransformPaletteView.Action) {
        switch action {
        case .flip(let horizontal): flipCurrentLayer(horizontal: horizontal)
        case .scale(let x, let y): applyCustomTransform(scaleX: x, scaleY: y)
        case .rotate(let degrees): applyCustomTransform(rotation: degrees)
        case .slant(let x, let y): applyCustomTransform(skew: x, verticalSkew: y)
        case .move(let x, let y): applyCustomTransform(offsetX: x, offsetY: y)
        case .align(let edge): alignSelection(edge)
        case .distribute(let horizontal): distributeSelection(horizontal: horizontal)
        case .combine(let operation): combineFromPalette(operation)
        }
    }

    func applyCustomTransform(scaleX: Double = 100, scaleY: Double = 100,
                              rotation: Double = 0, skew: Double = 0, verticalSkew: Double = 0,
                              offsetX: Double = 0, offsetY: Double = 0) {
        let pivot = transformationOrigin()
        let sx = scaleX / 100
        let sy = scaleY / 100
        let angle = rotation * Double.pi / 180
        let skewAngle = skew * Double.pi / 180
        let skewFactor = tan(skewAngle)
        let verticalFactor = tan(verticalSkew * .pi / 180)
        let cosA = cos(angle)
        let sinA = sin(angle)
        applyPointTransform { x, y in
            var px = (x - pivot.0) * sx
            let py = (y - pivot.1) * sy + verticalFactor * px
            px += skewFactor * py
            let rx = px * cosA - py * sinA
            let ry = px * sinA + py * cosA
            return (rx + pivot.0 + offsetX, ry + pivot.1 + offsetY)
        }
    }

    /// Applies a point transform to the selection (nodes, components, anchors)
    /// or, with nothing selected, to the whole layer.
    func applyPointTransform(_ transform: (Double, Double) -> (Double, Double)) {
        guard let layer = session.currentLayer else { return }
        let nodes = session.sizingNodes(in: layer)
        let origin = transform(0, 0)
        let ex = transform(1, 0)
        let ey = transform(0, 1)
        let matrix = [ex.0 - origin.0, ex.1 - origin.1, ey.0 - origin.0, ey.1 - origin.1, origin.0, origin.1]
        session.mutateCurrentLayer { session.applyEditorTransform(matrix, to: &$0, nodes: nodes) }
    }
}
