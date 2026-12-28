import AppKit
import TipusCore

extension MainWindowController {

    /// The inspector's component section follows the editor's selection.
    func updateComponentInspector() {
        let layer = session.currentLayer
        inspector.enableFitSteps(session.selection.contains { ref in
            guard let layer, layer.paths.indices.contains(ref.path) else { return false }
            let nodes = layer.paths[ref.path].nodes
            return nodes.indices.contains(ref.node) && nodes[ref.node].type == .offcurve
        })
        let selected = session.selectedComponents.filter { layer?.components.indices.contains($0) == true }
        let component = selected.count == 1 ? layer?.components[selected.first!] : nil
        let axes = component.flatMap { session.font.glyph(named: $0.ref)?.smartAxes } ?? []
        inspector.componentInspector.show(component, count: selected.count, axes: axes)
        let anchors = session.selectedAnchors.filter { layer?.anchors.indices.contains($0) == true }
        let anchorName = anchors.count == 1 && session.selection.isEmpty && session.selectedComponents.isEmpty
            ? layer?.anchors[anchors.first!].name : nil
        inspector.selectionInspector.show(selectionBox(), anchorName: anchorName)
    }

    /// The inspector renamed the selected anchor.
    func renameSelectedAnchor(_ name: String) {
        guard session.selectedAnchors.count == 1, let i = session.selectedAnchors.first else { return }
        var ok = false
        session.mutateCurrentLayer { ok = $0.renameAnchor(at: i, to: name) }
        updateComponentInspector()
        editor.needsDisplay = true
        if !ok { showError("Outra âncora já tem esse nome, ou o nome está vazio.") }
    }

    func selectionBox() -> SelectionBox? {
        guard let layer = session.currentLayer else { return nil }
        return session.selectionBox(in: layer, nodes: session.sizingNodes(in: layer))
    }

    /// The selection box was typed in: move/scale the selection to it.
    func changeSelectionBox(_ target: SelectionBox) {
        guard let box = selectionBox() else { return }
        let matrix = box.transform(to: target)
        guard let layer = session.currentLayer else { return }
        let nodes = session.sizingNodes(in: layer)
        session.mutateCurrentLayer { session.applyEditorTransform(matrix, to: &$0, nodes: nodes) }
        updateComponentInspector()
        editor.needsDisplay = true
    }

    /// The inspector edited the selected component.
    func changeSelectedComponent(_ component: Component) {
        guard session.selectedComponents.count == 1, let i = session.selectedComponents.first,
              let layer = session.currentLayer, layer.components.indices.contains(i),
              let glyph = session.currentGlyph else { return }
        if component.ref != layer.components[i].ref,
           !session.font.canUseComponent(component.ref, in: glyph.name) {
            updateComponentInspector()
            return showError("“\(component.ref)” não pode ser usado aqui: o glifo não existe ou usaria \(glyph.name) dentro dele.")
        }
        let font = session.font
        session.mutateCurrentLayer { layer in
            layer.components[i] = component
            // Turning automatic alignment back on puts the components on their anchors.
            if component.automaticAlignment { font.alignComponents(in: &layer) }
        }
        updateComponentInspector()
        editor.needsDisplay = true
    }
}

extension MainWindowController {

    // MARK: - Anchors

    /// Glifo → Adicionar âncora…: a named anchor on the selected node, or
    /// centred on the glyph at the x-height.
    @objc func addAnchorAction(_ sender: Any?) {
        guard let layer = session.currentLayer else { return NSSound.beep() }
        let field = NSTextField(string: layer.freeAnchorName("top"))
        field.widthAnchor.constraint(equalToConstant: 180).isActive = true
        guard runForm(title: "Adicionar âncora", message: "Nome da âncora (por exemplo top, bottom, _top, ogonek).",
                      rows: [("Nome", field)]) else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return NSSound.beep() }
        var point = (x: (layer.width / 2).rounded(), y: (session.font.masters.first { $0.id == session.currentMasterID }?.xHeight ?? 500))
        if session.selection.count == 1, let ref = session.selection.first,
           layer.paths.indices.contains(ref.path), layer.paths[ref.path].nodes.indices.contains(ref.node) {
            let node = layer.paths[ref.path].nodes[ref.node]
            point = (node.x, node.y)
        }
        var added = 0
        session.mutateCurrentLayer { added = $0.addAnchor(name: name, x: point.x, y: point.y) }
        session.selection.removeAll()
        session.selectedComponents.removeAll()
        editor.showAnchors = true
        session.selectedAnchors = [added]
        editor.needsDisplay = true
    }

    /// Double click on an anchor: a new name (unique in the layer).
    func renameAnchor(_ index: Int) {
        guard let layer = session.currentLayer, layer.anchors.indices.contains(index) else { return }
        let field = NSTextField(string: layer.anchors[index].name)
        field.widthAnchor.constraint(equalToConstant: 180).isActive = true
        guard runForm(title: "Renomear âncora", message: "Novo nome (único nesta camada).", rows: [("Nome", field)]) else { return }
        var ok = false
        session.mutateCurrentLayer { ok = $0.renameAnchor(at: index, to: field.stringValue) }
        if !ok { showError("Outra âncora já tem esse nome, ou o nome está vazio.") }
    }
}

extension MainWindowController {

    // MARK: - Guides

    /// Glifo → Adicionar guia: through two selected nodes, horizontal through
    /// one, or horizontal at the x-height with nothing selected.
    @objc func addGuideAction(_ sender: Any?) {
        guard let layer = session.currentLayer else { return NSSound.beep() }
        let nodes = session.selection.sorted { ($0.path, $0.node) < ($1.path, $1.node) }
            .filter { layer.paths.indices.contains($0.path) && layer.paths[$0.path].nodes.indices.contains($0.node) }
            .map { layer.paths[$0.path].nodes[$0.node] }
        let guide: Guide
        switch nodes.count {
        case 0:
            let height = session.font.masters.first { $0.id == session.currentMasterID }?.xHeight ?? 500
            guide = Guide(x: (layer.width / 2).rounded(), y: height)
        case 1: guide = Guide(x: nodes[0].x, y: nodes[0].y)
        case 2: guide = Guide.through((nodes[0].x, nodes[0].y), (nodes[1].x, nodes[1].y))
        default: return showError("Selecione até dois nós: um dá uma guia horizontal, dois dão a guia que passa por eles.")
        }
        var index = 0
        session.mutateCurrentLayer { index = $0.addGuide(guide) }
        session.selection.removeAll()
        session.selectedComponents.removeAll()
        session.selectedAnchors.removeAll()
        editor.showGuides = true
        session.selectedGuides = [index]
        editor.needsDisplay = true
    }
}

extension MainWindowController {

    // MARK: - Adding and decomposing components

    /// Glifo → Adicionar componente…: a glyph of the font as a component of
    /// the current layer (placed on its anchor when the layer is aligned
    /// automatically), selected.
    @objc func addComponentAction(_ sender: Any?) { chooseComponent(allMasters: false) }

    func chooseComponent(allMasters: Bool) {
        guard let glyph = session.currentGlyph, session.currentLayer != nil else { return NSSound.beep() }
        let names = session.font.componentCandidates(for: glyph.name)
        let box = NSComboBox()
        box.addItems(withObjectValues: names)
        box.completes = true
        box.numberOfVisibleItems = 16
        box.widthAnchor.constraint(equalToConstant: 220).isActive = true
        let targets = allMasters && mode == .font ? overview.selectedGlyphs.map { session.font.glyphs[$0].name } : [glyph.name]
        guard !targets.isEmpty else { return NSSound.beep() }
        let title = allMasters ? "Adicionar componente em todas as mestras" : "Adicionar componente"
        let message = targets.count == 1 ? "Glifo que entra como componente de \(glyph.name)."
            : "O componente será adicionado aos \(targets.count) glifos selecionados."
        guard runForm(title: title, message: message,
                      rows: [("Glifo", box)]) else { return }
        let name = box.stringValue.trimmingCharacters(in: .whitespaces)
        if let unsafe = targets.first(where: { !session.font.canUseComponent(name, in: $0) }) {
            return showError("“\(name)” não existe ou usaria \(unsafe) dentro dele.")
        }
        let font = session.font
        if allMasters {
            applyToMasters { layer in
                layer.paste(LayerClip(components: [Component(ref: name)]))
                font.alignComponents(in: &layer)
            }
            return
        }
        var index = 0
        session.mutateCurrentLayer { layer in
            layer.paste(LayerClip(components: [Component(ref: name)]))
            index = layer.components.count - 1
            font.alignComponents(in: &layer)
        }
        session.selection.removeAll()
        session.selectedComponents = [index]
        editor.needsDisplay = true
    }

    /// Glifo → Decompor componentes: the selected components (all of the
    /// layer when none is selected) become paths.
    @objc func decomposeComponentsAction(_ sender: Any?) {
        guard let layer = session.currentLayer, !layer.components.isEmpty else { return NSSound.beep() }
        let chosen = session.selectedComponents.isEmpty ? nil : session.selectedComponents
        let font = session.font
        session.mutateCurrentLayer { $0 = font.decomposingComponents(chosen, in: $0) }
        session.selection.removeAll()
        editor.needsDisplay = true
    }
}

extension MainWindowController {
    @objc func alignSelectedPointsAction(_ sender: Any?) {
        guard mode == .edit, editor.tool.selectsNodes, session.selectedGuides.isEmpty,
              var layer = session.currentLayer else { return NSSound.beep() }
        let master = session.font.masters.firstIndex { $0.id == session.currentMasterID }
        let italicAngle = master.map { session.font.italicAngle(ofMaster: $0) } ?? 0
        let nodes = session.selection.sorted { ($0.path, $0.node) < ($1.path, $1.node) }
        let before = layer
        if session.selectedComponents.isEmpty {
            guard layer.alignSelectedPoints(nodes: nodes.map { ($0.path, $0.node) },
                                            anchors: session.selectedAnchors, italicAngle: italicAngle,
                                            origin: inspector.originPicker.origin, freeOrigin: transformationReference) else {
                return NSSound.beep()
            }
        } else {
            guard session.selectedComponents.count == 1, let component = session.selectedComponents.first,
                  session.selectedAnchors.isEmpty, nodes.count == 1, let target = nodes.first,
                  session.font.alignComponent(component, toNode: target.node, inPath: target.path, layer: &layer)
            else { return NSSound.beep() }
        }
        guard layer != before else { return }
        session.mutateCurrentLayer { $0 = layer }
    }

    private func applyAlignment(_ layer: Layer) {
        guard layer != session.currentLayer else { return }
        session.mutateCurrentLayer { $0 = layer }
        updateComponentInspector()
        editor.needsDisplay = true
    }

    func alignSelection(_ edge: AlignEdge) {
        guard var layer = session.currentLayer, session.selection.count + session.selectedComponents.count
                + session.selectedAnchors.count > 1 else { return NSSound.beep() }
        let bounds = session.componentBounds(in: layer)
        layer.align(edge, nodes: session.selection.map { ($0.path, $0.node) },
                    components: session.selectedComponents, anchors: session.selectedAnchors, componentBounds: bounds)
        applyAlignment(layer)
    }

    func distributeSelection(horizontal: Bool) {
        guard var layer = session.currentLayer else { return }
        let bounds = session.componentBounds(in: layer)
        layer.distribute(horizontal: horizontal, nodes: session.selection.map { ($0.path, $0.node) },
                         components: session.selectedComponents, anchors: session.selectedAnchors, componentBounds: bounds)
        applyAlignment(layer)
    }

    var canAlignToMetric: Bool {
        mode == .edit && editor.tool.selectsNodes && session.selectedGuides.isEmpty
            && (!session.selection.isEmpty || !session.selectedAnchors.isEmpty || !session.selectedComponents.isEmpty)
    }

    @discardableResult
    func alignToMetric(_ reference: MetricReference, edge: AlignEdge) -> Bool {
        guard canAlignToMetric, var layer = session.currentLayer,
              let master = session.font.masters.first(where: { $0.id == session.currentMasterID }) else { return false }
        let bounds = session.componentBounds(in: layer)
        guard layer.alignToMetric(reference, master: master, edge: edge,
                                  nodes: session.selection.map { ($0.path, $0.node) },
                                  components: session.selectedComponents, anchors: session.selectedAnchors,
                                  componentBounds: bounds) else { return false }
        applyAlignment(layer)
        return true
    }

    @objc func alignToMetricAction(_ sender: Any?) {
        guard canAlignToMetric, let master = session.font.masters.first(where: { $0.id == session.currentMasterID })
        else { return NSSound.beep() }
        let reference = NSPopUpButton()
        let options = MetricReference.allCases
        for metric in options {
            let value = metric.y(in: master)
            reference.addItem(withTitle: "\(metric.label)  ·  \(GlyphsFile.number(value))")
        }
        let initial = inspector.originPicker.metric ?? .baseline
        reference.selectItem(at: options.firstIndex(of: initial) ?? 0)
        let anchor = NSPopUpButton()
        let edges: [AlignEdge] = [.bottom, .centerY, .top]
        anchor.addItems(withTitles: ["Base da seleção", "Centro da seleção", "Topo da seleção"])
        switch initial {
        case .xHeight, .capHeight, .ascender: anchor.selectItem(at: 2)
        case .halfXHeight, .halfCapHeight, .layerCenter: anchor.selectItem(at: 1)
        default: break
        }
        guard runForm(title: "Alinhar à métrica", message: "Move a seleção em bloco na vertical no master \(master.name).",
                      rows: [("Posição", anchor), ("Métrica", reference)]) else { return }
        if !alignToMetric(options[reference.indexOfSelectedItem], edge: edges[anchor.indexOfSelectedItem]) {
            showError("Confira se há componentes bloqueados ou sem contorno na seleção.")
        }
    }
}

extension MainWindowController {
    /// Context menu: automatic alignment on or off for the selected components
    /// (on when any of them is off).
    @objc func toggleComponentAlignmentAction(_ sender: Any?) {
        guard let layer = session.currentLayer else { return }
        let selected = session.selectedComponents.filter(layer.components.indices.contains)
        guard !selected.isEmpty else { return NSSound.beep() }
        let turnOn = selected.contains { !layer.components[$0].automaticAlignment }
        let font = session.font
        session.mutateCurrentLayer { layer in
            for i in selected { layer.components[i].automaticAlignment = turnOn }
            if turnOn { font.alignComponents(in: &layer) }
        }
        updateComponentInspector()
        editor.needsDisplay = true
    }

    /// Context menu: opens the selected component's base glyph.
    @objc func openComponentBaseAction(_ sender: Any?) {
        guard let layer = session.currentLayer, session.selectedComponents.count == 1, let i = session.selectedComponents.first,
              layer.components.indices.contains(i), let index = session.font.glyphIndex(named: layer.components[i].ref)
        else { return NSSound.beep() }
        openGlyphInEditor(index)
    }
}
