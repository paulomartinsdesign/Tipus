import Foundation
import TipusCore

struct NodeRef: Hashable {
    var path: Int
    var node: Int
}

/// Mutable editing session shared by the window, sidebar and canvas.
final class FontSession {
    private(set) var editingContextID = UUID()
    var font: FontDocument
    var currentMasterID: String
    /// A brace/bracket layer of the current glyph being edited instead of the
    /// master layer; cleared when the glyph or the master changes.
    var currentLayerID: String?
    var currentGlyphIndex: Int = 0
    /// The color palette color glyphs are drawn with (CPAL index).
    var shownPalette = 0
    var selectedCurveEnd: NodeRef? {
        didSet { if selectedCurveEnd != oldValue { onComponentSelectionChange?() } }
    }
    var selection: Set<NodeRef> = [] {
        didSet {
            if selection != oldValue {
                if selectedCurveEnd != nil { selectedCurveEnd = nil }
                else { onComponentSelectionChange?() }
            }
        }
    }
    /// Components selected in the editor (indices in the current layer's components).
    var selectedComponents = Set<Int>() {
        didSet { if selectedComponents != oldValue { onComponentSelectionChange?() } }
    }
    var onComponentSelectionChange: (() -> Void)?
    /// Anchors selected in the editor (indices in the current layer's anchors).
    var selectedAnchors = Set<Int>() {
        didSet { if selectedAnchors != oldValue { onComponentSelectionChange?() } }
    }
    /// Local guides selected in the editor.
    var selectedGuides = Set<Int>() {
        didSet { if selectedGuides != oldValue { onComponentSelectionChange?() } }
    }
    var onChange: (() -> Void)?
    /// The font as last opened or saved.
    private(set) var savedFont: FontDocument

    private var undoStack: [FontDocument] = []
    private var previewBase: FontDocument?
    private var redoStack: [FontDocument] = []
    private let undoLimit = 100

    init(font: FontDocument) {
        self.font = font
        self.savedFont = font
        self.currentMasterID = font.masters.first?.id ?? "master-1"
        if !font.glyphs.isEmpty {
            self.currentGlyphIndex = 0
        }
    }

    var currentGlyphIndexIfValid: Int? {
        font.glyphs.indices.contains(currentGlyphIndex) ? currentGlyphIndex : nil
    }

    var currentGlyph: Glyph? {
        guard font.glyphs.indices.contains(currentGlyphIndex) else { return nil }
        return font.glyphs[currentGlyphIndex]
    }

    var currentLayerIndex: Int? {
        guard let glyph = currentGlyph else { return nil }
        if let id = currentLayerID, let index = glyph.layers.firstIndex(where: { $0.layerId == id }) {
            return index
        }
        if let index = glyph.layers.firstIndex(where: { $0.layerId == currentMasterID }) {
            return index
        }
        return glyph.layers.indices.first
    }

    /// The layer being edited: the current layer, or its background as a
    /// layer while `editingBackground` is on.
    var currentLayer: Layer? {
        guard font.glyphs.indices.contains(currentGlyphIndex),
              let li = currentLayerIndex else { return nil }
        let layer = font.glyphs[currentGlyphIndex].layers[li]
        return editingBackground ? layer.backgroundLayer : layer
    }

    /// The current layer itself (never its background).
    var currentForegroundLayer: Layer? {
        guard font.glyphs.indices.contains(currentGlyphIndex),
              let li = currentLayerIndex else { return nil }
        return font.glyphs[currentGlyphIndex].layers[li]
    }

    /// Edit Background (⌘B): the tools work on the background of the current layer.
    var editingBackground = false {
        didSet {
            selection.removeAll()
        selectedComponents.removeAll()
        selectedAnchors.removeAll()
        selectedGuides.removeAll()
            notifyChange()
        }
    }

    /// Writes back the layer being edited (into the background while editing it).
    func storeCurrentLayer(_ layer: Layer) {
        guard font.glyphs.indices.contains(currentGlyphIndex), let li = currentLayerIndex else { return }
        if editingBackground {
            font.glyphs[currentGlyphIndex].layers[li].setBackground(from: layer)
        } else {
            font.glyphs[currentGlyphIndex].layers[li] = layer
        }
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    func selectGlyph(index: Int, notify: Bool = true) {
        guard font.glyphs.indices.contains(index) else { return }
        if index != currentGlyphIndex { currentLayerID = nil }
        currentGlyphIndex = index
        selection.removeAll()
        selectedComponents.removeAll()
        selectedAnchors.removeAll()
        selectedGuides.removeAll()
        if notify { notifyChange() }
    }

    // Visibility belongs to this document window, never to the font file.
    var layerReferences = LayerReferences()
    var syncLayerSelection = true

    func selectMaster(id: String) {
        let previous = currentLayer
        currentMasterID = id
        currentLayerID = nil
        syncSelection(from: previous)
        notifyChange()
    }

    /// Edits a layer of the current glyph: a master layer, or a brace/bracket
    /// layer (its master becomes the current master).
    func selectLayer(id: String) {
        guard let layer = currentGlyph?.layers.first(where: { $0.layerId == id }) else { return }
        let previous = currentLayer
        currentMasterID = layer.associatedMasterId ?? layer.layerId
        currentLayerID = layer.isMasterLayer ? nil : id
        syncSelection(from: previous)
        notifyChange()
    }

    private func syncSelection(from previous: Layer?) {
        selectedGuides.removeAll()
        guard syncLayerSelection, let previous, let next = currentLayer else {
            selection.removeAll()
            selectedComponents.removeAll()
            selectedAnchors.removeAll()
            return
        }
        let compatible = previous.paths.count == next.paths.count && zip(previous.paths, next.paths).allSatisfy {
            $0.closed == $1.closed && $0.nodes.map(\.type) == $1.nodes.map(\.type)
        }
        selection = compatible ? selection.filter {
            next.paths.indices.contains($0.path) && next.paths[$0.path].nodes.indices.contains($0.node)
        } : []
        selectedComponents = selectedComponents.filter {
            previous.components.indices.contains($0) && next.components.indices.contains($0)
                && previous.components[$0].ref == next.components[$0].ref
        }
        let names = Set(selectedAnchors.compactMap { previous.anchors.indices.contains($0) ? previous.anchors[$0].name : nil })
        selectedAnchors = Set(next.anchors.indices.filter { names.contains(next.anchors[$0].name) })
    }

    func revertChanges() {
        guard hasUnsavedChanges else { return }
        pushUndoSnapshot()
        editingContextID = UUID()
        font = savedFont
        clampState()
        syncSelection(from: nil)
        notifyChange()
    }

    private var recovered = false
    var hasUnsavedChanges: Bool { recovered || font != savedFont }

    /// Undo and redo snapshots refer to the same images after moving the document.
    func relocateImagePaths(from source: URL, to destination: URL) {
        guard source.standardizedFileURL != destination.standardizedFileURL else { return }
        font.relocateImagePaths(from: source, to: destination)
        previewBase?.relocateImagePaths(from: source, to: destination)
        for i in undoStack.indices { undoStack[i].relocateImagePaths(from: source, to: destination) }
        for i in redoStack.indices { redoStack[i].relocateImagePaths(from: source, to: destination) }
    }

    func markSaved() {
        recovered = false
        savedFont = font
    }

    func replace(font: FontDocument, recovered: Bool = false) {
        self.recovered = recovered
        layerReferences = LayerReferences()
        editingContextID = UUID()
        self.font = font
        currentLayerID = nil
        savedFont = font
        currentMasterID = font.masters.first?.id ?? "master-1"
        currentGlyphIndex = font.glyphs.isEmpty ? 0 : 0
        selection.removeAll()
        selectedComponents.removeAll()
        selectedAnchors.removeAll()
        selectedGuides.removeAll()
        undoStack.removeAll()
        redoStack.removeAll()
        notifyChange()
    }

    // MARK: - Mutation

    func pushUndoSnapshot() {
        undoStack.append(font)
        if undoStack.count > undoLimit { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    func mutate(_ body: (inout FontDocument) -> Void) {
        pushUndoSnapshot()
        let previous = font
        body(&font)
        realignComposites(from: previous)
        notifyChange()
    }

    /// Automatically aligned composites follow the glyphs an edit changed.
    private func realignComposites(from previous: FontDocument) {
        guard previous.glyphs.count == font.glyphs.count else { return }
        let changed = Set(font.glyphs.indices.filter { font.glyphs[$0] != previous.glyphs[$0] }.map { font.glyphs[$0].name })
        guard !changed.isEmpty || font.kerning != previous.kerning else { return }
        font.realignComposites(using: changed, previous: previous)
    }

    func fitSelectedCurves(_ fit: CurveFit) {
        guard var layer = currentLayer, !selection.isEmpty else { return }
        let original = layer.paths
        for (index, refs) in Dictionary(grouping: selection, by: \.path) where layer.paths.indices.contains(index) {
            layer.paths[index].fitCurve(handles: Set(refs.map(\.node)), using: fit)
        }
        guard layer.paths != original else { return }
        mutateCurrentLayer { $0.paths = layer.paths }
    }

    func applyEditorTransform(_ matrix: [Double], to layer: inout Layer, nodes: Set<NodeRef>? = nil) {
        let selected = nodes ?? selection
        if selected.isEmpty && selectedComponents.isEmpty && selectedAnchors.isEmpty && selectedGuides.isEmpty {
            layer.applyTransform(matrix)
        } else {
            layer.applyTransform(matrix, nodes: selected.map { ($0.path, $0.node) },
                                 components: selectedComponents, anchors: selectedAnchors, guides: selectedGuides)
        }
    }

    func mutateCurrentLayer(_ body: (inout Layer) -> Void) {
        guard font.glyphs.indices.contains(currentGlyphIndex),
              let li = currentLayerIndex else { return }
        if editingBackground, var background = currentLayer {
            pushUndoSnapshot()
            body(&background)
            storeCurrentLayer(background)
            return notifyChange()
        }
        pushUndoSnapshot()
        let before = font.glyphs[currentGlyphIndex].layers[li]
        body(&font.glyphs[currentGlyphIndex].layers[li])
        // Corner components stay on their nodes when nodes come and go.
        font.glyphs[currentGlyphIndex].layers[li].keepCornerHints(after: before)
        var previous = font
        previous.glyphs[currentGlyphIndex].layers[li] = before
        font.realignComposites(using: [font.glyphs[currentGlyphIndex].name], previous: previous)
        notifyChange()
    }

    /// A change shown while a dialog is open: each call starts again from the
    /// font as it was before the first one, and nothing goes on the undo stack.
    func previewChange(_ body: (inout FontDocument) -> Void) {
        let base = previewBase ?? font
        previewBase = base
        var edited = base
        body(&edited)
        font = edited
        notifyChange()
    }

    /// Puts back the font as it was before the preview.
    func endPreview() {
        guard let base = previewBase else { return }
        previewBase = nil
        font = base
        notifyChange()
    }

    func notifyChange() {
        onChange?()
    }

    // MARK: - Undo

    func undo() {
        editingContextID = UUID()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(font)
        font = previous
        clampState()
        notifyChange()
    }

    func redo() {
        editingContextID = UUID()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(font)
        font = next
        clampState()
        notifyChange()
    }

    private func clampState() {
        if font.glyphs.isEmpty {
            currentGlyphIndex = 0
        } else {
            currentGlyphIndex = min(currentGlyphIndex, font.glyphs.count - 1)
        }
        if !font.masters.contains(where: { $0.id == currentMasterID }) {
            currentMasterID = font.masters.first?.id ?? "master-1"
        }
        if let id = currentLayerID, currentGlyph?.layers.contains(where: { $0.layerId == id }) != true {
            currentLayerID = nil
        }
        selection = selection.filter { ref in
            guard let layer = currentLayer else { return false }
            return layer.paths.indices.contains(ref.path) &&
                layer.paths[ref.path].nodes.indices.contains(ref.node)
        }
    }

    // MARK: - Node operations

    func deleteSelection() {
        guard !selection.isEmpty || !selectedComponents.isEmpty || !selectedAnchors.isEmpty || !selectedGuides.isEmpty,
              font.glyphs.indices.contains(currentGlyphIndex), var layer = currentLayer else { return }
        pushUndoSnapshot()
        let before = layer
        layer.removeComponents(selectedComponents)
        layer.removeAnchors(selectedAnchors)
        layer.removeGuides(selectedGuides)
        let byPath = Dictionary(grouping: selection, by: { $0.path })
        for (pathIndex, refs) in byPath where layer.paths.indices.contains(pathIndex) {
            // Handles go with their node, and the path stays a valid outline.
            layer.paths[pathIndex] = layer.paths[pathIndex].deletingNodes(Set(refs.map { $0.node }))
        }
        layer.paths.removeAll { $0.nodes.isEmpty }
        layer.keepCornerHints(after: before)
        storeCurrentLayer(layer)
        selection.removeAll()
        selectedComponents.removeAll()
        selectedAnchors.removeAll()
        selectedGuides.removeAll()
        notifyChange()
    }

    func setNodeType(_ type: NodeType) {
        guard !selection.isEmpty, font.glyphs.indices.contains(currentGlyphIndex),
              var layer = currentLayer else { return }
        pushUndoSnapshot()
        for ref in selection where layer.paths.indices.contains(ref.path) &&
            layer.paths[ref.path].nodes.indices.contains(ref.node) {
            layer.paths[ref.path].nodes[ref.node].type = type
        }
        storeCurrentLayer(layer)
        notifyChange()
    }

    /// ⌥ + arrows: selected handles move along their own direction only.
    func nudgeHandlesKeepingDirection(dx: Double, dy: Double) {
        guard !selection.isEmpty, var layer = currentLayer else { return }
        pushUndoSnapshot()
        layer.nudgeHandlesKeepingDirection(selection.map { ($0.path, $0.node) }, dx: dx, dy: dy)
        storeCurrentLayer(layer)
        notifyChange()
    }

    func nudgeSelection(dx: Double, dy: Double, scalingCurves: Bool = false, handles: Bool = true) {
        guard !selection.isEmpty || !selectedComponents.isEmpty || !selectedAnchors.isEmpty || !selectedGuides.isEmpty,
              font.glyphs.indices.contains(currentGlyphIndex), var layer = currentLayer else { return }
        pushUndoSnapshot()
        layer.moveComponents(selectedComponents, dx: dx, dy: dy)
        layer.moveAnchors(selectedAnchors, dx: dx, dy: dy)
        layer.moveGuides(selectedGuides, dx: dx, dy: dy)
        if scalingCurves {
            layer.nudgeNodes(selection.map { ($0.path, $0.node) }, dx: dx, dy: dy)
        } else {
            layer.moveNodes(selection.map { ($0.path, $0.node) }, dx: dx, dy: dy, handles: handles)
        }
        storeCurrentLayer(layer)
        notifyChange()
    }
}
