import AppKit
import TipusCore

// Stable tags are part of the user's keyboard shortcut IDs.
enum DisplayOption: Int, CaseIterable {
    case nodes = 1
    case handles = 2
    case metricNames = 3
    case anchors = 4
    case data = 5
    case guides = 6
    case measurement = 7
    case bounds = 8
    case compatibility = 9
    case distance = 10
    case allMasters = 11
    case previewFill = 12

    case annotations = 13
    case pixelPreview = 14
    case groupMembers = 15
    case stemThickness = 16
    case layerBounds = 17
    case centerStems = 18

    var property: ReferenceWritableKeyPath<EditorView, Bool> {
        switch self {
        case .annotations: return \.showAnnotations
        case .pixelPreview: return \.showPixelPreview
        case .groupMembers: return \.showGroupMembers
        case .stemThickness: return \.showStemThickness
        case .centerStems: return \.showCenterStems
        case .nodes: return \.showNodes
        case .handles: return \.showHandles
        case .metricNames: return \.showMetricNames
        case .anchors: return \.showAnchors
        case .data: return \.showData
        case .guides: return \.showGuides
        case .measurement: return \.showMeasurement
        case .bounds: return \.showBounds
        case .layerBounds: return \.showLayerBounds
        case .compatibility: return \.showCompatibility
        case .distance: return \.showDistance
        case .allMasters: return \.showAllMasters
        case .previewFill: return \.showFill
        }
    }
}

extension EditorView {
    func drawOtherMasters(_ glyph: Glyph, excluding active: Layer) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: origin.x, y: origin.y)
        context.scaleBy(x: scale, y: scale)
        context.setLineWidth(1 / scale)
        let font = session.font
        let activeID = session.currentForegroundLayer?.layerId ?? active.layerId
        for layer in glyph.layers where layer.layerId != activeID {
            let id = layer.layerId
            guard (tool == .allLayers && layer.isMasterLayer) || session.layerReferences.visible(id, in: font) else { continue }
            let path = GlyphPathBuilder.path(for: layer, font: font, masterID: layer.associatedMasterId ?? id)
            let color = session.layerReferences.color(for: id)
            context.setStrokeColor(color.withAlphaComponent(0.4).cgColor)
            context.addPath(path)
            context.strokePath()
        }
    }

    func drawMenuOverlays(_ layer: Layer, master: FontMaster?) {
        if showAnnotations || tool == .annotation { drawAnnotations(layer) }
        if showCenterStems { drawStemMeasurements(layer) }
        if showPixelPreview || showGroupMembers { drawGlyphSamples(layer) }
        if showLayerBounds, let box = session.font.outlineBounds(of: layer) {
            let min = toView(CGPoint(x: box.minX, y: box.minY))
            let max = toView(CGPoint(x: box.maxX, y: box.maxY))
            let outline = NSBezierPath(rect: CGRect(x: min.x, y: min.y, width: max.x - min.x, height: max.y - min.y))
            outline.setLineDash([4, 3], count: 2, phase: 0)
            NSColor.controlAccentColor.setStroke()
            outline.stroke()
        }
        if showMeasurement, layer.width > 0 {
            let y = (master?.xHeight ?? 500) / 2
            drawMeasurement(CGPoint(x: 0, y: y), CGPoint(x: layer.width, y: y))
        }
        if showDistance, session.selection.count == 2 {
            let points = session.selection.compactMap { ref -> CGPoint? in
                guard layer.paths.indices.contains(ref.path), layer.paths[ref.path].nodes.indices.contains(ref.node) else { return nil }
                let n = layer.paths[ref.path].nodes[ref.node]
                return CGPoint(x: n.x, y: n.y)
            }.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
            if points.count == 2 { drawMeasurement(points[0], points[1]) }
        }
    }
}

extension MainWindowController {
    @objc func actualSize(_ sender: Any?) {
        ensureEditorVisible()
        editor.zoom(by: 1 / editor.scale)
    }

    @objc func toggleSelectionSync(_ sender: Any?) { session.syncLayerSelection.toggle() }

    @objc func toggleDisplayOption(_ item: NSMenuItem) {
        guard let option = DisplayOption(rawValue: item.tag) else { return }
        editor[keyPath: option.property].toggle()
        switch option {
        case .compatibility: editContainer.update(font: session.font, session: session)
        case .stemThickness:
            UserDefaults.standard.set(editor.showStemThickness, forKey: EditorView.stemPreference)
        case .anchors where !editor.showAnchors: session.selectedAnchors.removeAll()
        case .guides where !editor.showGuides: session.selectedGuides.removeAll()
        case .nodes where !editor.showNodes: session.selection.removeAll()
        case .handles where !editor.showHandles:
            if let layer = session.currentLayer {
                session.selection = session.selection.filter { ref in
                    layer.paths.indices.contains(ref.path) && layer.paths[ref.path].nodes.indices.contains(ref.node)
                        && layer.paths[ref.path].nodes[ref.node].type.isOnCurve
                }
            }
        case .metricNames where editor.showMetricNames && !editor.showMetrics: toggleMetrics(nil)
        default: break
        }
    }

    func validateMainMenuCommand(_ item: NSMenuItem) -> Bool? {
        func checked(_ flag: Bool, enabled: Bool = true) -> Bool {
            item.state = flag ? .on : .off
            return enabled
        }
        switch item.action {
        case #selector(toggleDisplayOption(_:)):
            guard let option = DisplayOption(rawValue: item.tag) else { return false }
            let available = option == .allMasters || option == .compatibility ? session.font.masters.count > 1
                : option != .handles || editor.showNodes
            return checked(editor[keyPath: option.property], enabled: available && mode == .edit)
        case #selector(toggleSelectionSync(_:)): return checked(session.syncLayerSelection)
        case #selector(toggleMetrics(_:)): return checked(editor.showMetrics)
        case #selector(toggleShowBackgroundAction(_:)): return checked(editor.showBackground, enabled: mode == .edit)
        case #selector(toggleEditBackgroundAction(_:)): return checked(session.editingBackground, enabled: mode == .edit)
        case #selector(toggleShowHintsAction(_:)): return checked(editor.showHints, enabled: mode == .edit)
        case #selector(toggleSidebarAction(_:)): return checked(sidebarVisible)
        case #selector(toggleInspectorAction(_:)): return checked(inspectorVisible)
        case #selector(revertDocument(_:)): return session.hasUnsavedChanges
        case #selector(showGlyphPreview(_:)): return checked(glyphPreview?.isVisible == true)
        case #selector(extrudeFilter(_:)), #selector(roundedFontFilter(_:)), #selector(makeLinesFilter(_:)),
             #selector(shapeOrderFilter(_:)), #selector(exportGlyphImage(_:)):
            return session.currentLayer != nil
        case #selector(saveDocument(_:)), #selector(saveDocumentAs(_:)), #selector(saveAllDocuments(_:)):
            return !session.font.isReadOnlyFormat
        case #selector(repeatScript(_:)):
            item.title = lastScript.map { "Executar novamente: " + $0.title } ?? "Executar último script"
            return !runningScript && lastScript != nil
        case #selector(AppDelegate.repeatFilter(_:)):
            item.title = lastFilterTitle.map { "Re-executar: " + $0 } ?? "Re-executar último filtro"
            return lastFilter != nil && session.currentLayer != nil
        case #selector(addImage(_:)), #selector(transformMetrics(_:)), #selector(setBackgroundFromLayer(_:)):
            return session.currentLayer != nil && !session.editingBackground
        case #selector(interpolateBackground(_:)):
            return !session.editingBackground && session.currentLayer?.background?.isEmpty == false
        case #selector(reconnectNodes(_:)): return reconnectedLayer() != nil
        case #selector(sharpenCorner(_:)): return sharpenedLayer() != nil
        case #selector(openCorners(_:)): return !session.selection.isEmpty
        case #selector(convertToCubic(_:)), #selector(convertToQuadratic(_:)):
            return canConvertPaths(toCubic: item.action == #selector(convertToCubic(_:)))
        case #selector(roundCoordinates(_:)), #selector(transformOutlines(_:)), #selector(setDefaultAnchors(_:)),
             #selector(resetDefaultAnchors(_:)): return session.currentLayer != nil
        case #selector(updateGlyphData(_:)): return session.currentGlyph != nil
        case #selector(closeTabAction(_:)): return mode == .edit && selectedEditText != nil
        case #selector(reopenClosedTabAction(_:)): return !closedEditTexts.isEmpty
        case #selector(AppDelegate.nextMasterByNumber(_:)):
            let masters = session.font.masters
            guard masters.indices.contains(item.tag - 1) else { return false }
            return checked(session.currentMasterID == masters[item.tag - 1].id)
        default: return nil
        }
    }
}
