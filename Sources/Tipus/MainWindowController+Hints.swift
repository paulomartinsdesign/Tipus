import AppKit
import TipusCore

extension MainWindowController {

    // MARK: - PostScript hints

    /// View → Color Palette → Palette n: the palette color glyphs are drawn with.
    @objc func showPaletteAction(_ sender: NSMenuItem) {
        guard session.font.colorPalettes.indices.contains(sender.tag) else { return NSSound.beep() }
        session.shownPalette = sender.tag
        editor.needsDisplay = true
        updateLightweight()
        if mode == .font { refreshOverview() }
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if activeWelcome != nil, let action = item.action {
            return ["newDocument:", "newProject:", "newFromGlyphSets:", "openDocument:", "openRecent:",
                    "clearRecent:", "closeTabOrWindow:", "showKeyboardShortcuts:", "showWelcome:"]
                .contains(NSStringFromSelector(action))
        }
        if let valid = validateMainMenuCommand(item) { return valid }
        if item.action == #selector(alignToMetricAction(_:)) { return canAlignToMetric }
        if item.action == #selector(saveGlyphs2Copy(_:)) { return glyphs2Source != nil }
        if item.action == #selector(trueTypeHintAction(_:)) { return layerAfterHintCommand(item) != nil }
        if item.action == #selector(toggleReferenceImage(_:)) {
            item.state = editor.showReferenceImage ? .on : .off
            return mode == .edit
        }
        if item.action == #selector(setGridOrderAction(_:)) {
            item.state = item.tag == overview.gridOrder.rawValue ? .on : .off
            return mode == .font && fontViewMode == .grid
        }
        if item.action == #selector(resetListOrderAction(_:)) {
            return mode == .font && fontViewMode == .list && overview.hasListSort
        }
        if item.action == #selector(showPaletteAction(_:)) {
            let count = session.font.colorPalettes.count
            item.isHidden = item.tag >= max(count, 1)
            item.state = item.tag == min(session.shownPalette, max(count - 1, 0)) && count > 0 ? .on : .off
            return item.tag < count
        }
        return true
    }

    /// View → Show Hints.
    @objc func toggleShowHintsAction(_ sender: Any?) {
        editor.showHints.toggle()
    }

    /// Selected on-curve nodes, in selection order by position.
    private var selectedHintNodes: [(path: Int, node: Int)] {
        guard let layer = session.currentLayer else { return [] }
        return session.selection
            .filter { layer.paths.indices.contains($0.path) && layer.paths[$0.path].nodes.indices.contains($0.node)
                && layer.paths[$0.path].nodes[$0.node].type.isOnCurve }
            .sorted { ($0.path, $0.node) < ($1.path, $1.node) }
            .map { ($0.path, $0.node) }
    }

    @objc func addHorizontalHintAction(_ sender: Any?) { addHint(horizontal: true) }
    @objc func addVerticalHintAction(_ sender: Any?) { addHint(horizontal: false) }

    /// Two selected nodes make a stem; one node, with a horizontal hint, a
    /// ghost hint (top or bottom by its height in the glyph).
    private func addHint(horizontal: Bool) {
        let nodes = selectedHintNodes
        guard nodes.count == 2 || (nodes.count == 1 && horizontal) else {
            return showError(horizontal
                ? "Selecione dois nós (uma haste) ou um nó (hint fantasma) para o hint horizontal."
                : "Selecione os dois nós que limitam a haste vertical.")
        }
        var added = false
        session.mutateCurrentLayer { layer in
            added = nodes.count == 2 ? layer.addStemHint(horizontal: horizontal, from: nodes[0], to: nodes[1])
                                     : layer.addGhostHint(at: nodes[0])
        }
        if !added { NSSound.beep() }
        editor.showHints = true
    }

    /// Removes the hints on the selected nodes, or every stem and ghost hint
    /// of the layer when nothing is selected.
    @objc func removeHintsAction(_ sender: Any?) {
        let nodes = selectedHintNodes
        var removed = 0
        session.mutateCurrentLayer { layer in
            removed = layer.removePostScriptHints(touching: nodes.isEmpty ? nil : nodes)
        }
        if removed == 0 { NSSound.beep() }
    }
}
