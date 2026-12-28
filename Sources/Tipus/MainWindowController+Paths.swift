import AppKit
import TipusCore

extension MainWindowController {

    // MARK: - Path commands

    @objc func rotateToolAction(_ sender: Any?) { activateTool(.rotate) }
    @objc func scaleToolAction(_ sender: Any?) { activateTool(.scale) }
    @objc func knifeToolAction(_ sender: Any?) { activateTool(.knife) }
    @objc func rectangleToolAction(_ sender: Any?) { activateTool(.rectangle) }
    @objc func ellipseToolAction(_ sender: Any?) { activateTool(.ellipse) }
    @objc func measureToolAction(_ sender: Any?) { activateTool(.measure) }
    @objc func textToolAction(_ sender: Any?) { activateTool(.text) }

    /// Snapshot hook: sends key presses to the editor (⌫ ← → ↑ ↓ ⏎ ⇱ ⇲ as those keys;
    /// ␣ holds the Space preview.
    /// ⌃ ⌥ ⌘ ⇧ before a key hold those modifiers for it; ◻ adds a placeholder, ⧉ copies, ✂ cuts, ⎘ pastes, ▣ selects all).
    func typeInEditor(_ text: String) {
        let codes: [Character: UInt16] = ["␣": 49, "⌫": 51, "←": 123, "→": 124, "⏎": 36, "↑": 126, "↓": 125, "⇱": 115, "⇲": 119, "⎋": 53, "⇥": 48]
        let modifiers: [Character: NSEvent.ModifierFlags] = ["⌃": .control, "⌥": .option, "⌘": .command, "⇧": .shift]
        var flags: NSEvent.ModifierFlags = []
        for ch in text {
            if let flag = modifiers[ch] { flags.insert(flag); continue }
            if ch == "◻" { addPlaceholderAction(nil); continue }
            if ch == "⧉" { editor.copy(nil); continue }
            if ch == "⎘" { editor.paste(nil); continue }
            if ch == "✂" { editor.cut(nil); continue }
            if ch == "▣" { selectAllNodes(nil); continue }
            let chars = codes[ch] == nil ? String(ch) : ""
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                            windowNumber: window?.windowNumber ?? 0, context: nil, characters: chars,
                                            charactersIgnoringModifiers: chars, isARepeat: false, keyCode: codes[ch] ?? 0) {
                editor.keyDown(with: event)
            }
            flags = []
        }
    }

    /// Snapshot hook: a mouse click on the editor at a point in font units
    /// (relative to the glyph being edited); ⇧ when `shift`.
    func clickInEditor(x: Double, y: Double, shift: Bool = false, option: Bool = false, double: Bool = false) {
        let point = editor.convert(editor.toView(CGPoint(x: x, y: y)), to: nil)
        var flags: NSEvent.ModifierFlags = []
        if shift { flags.insert(.shift) }
        if option { flags.insert(.option) }
        for count in double ? [1, 2] : [1] {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
                                                     timestamp: 0, windowNumber: window?.windowNumber ?? 0, context: nil,
                                                     eventNumber: 0, clickCount: count, pressure: 1) else { continue }
                if type == .leftMouseDown { editor.mouseDown(with: event) } else { editor.mouseUp(with: event) }
            }
        }
    }

    /// Snapshot hook: a mouse drag on the editor between two points in font
    /// units, in a few steps.
    func dragInEditor(from a: CGPoint, to b: CGPoint, steps: Int = 5) {
        // Project the full gesture once. A hand drag moves the editor's
        // origin, which would otherwise get added again on each event.
        let start = editor.convert(editor.toView(a), to: nil)
        let end = editor.convert(editor.toView(b), to: nil)
        func event(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                               timestamp: 0, windowNumber: window?.windowNumber ?? 0, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)
        }
        let count = max(steps, 1)
        let path = (0...count).map { i -> CGPoint in
            let t = CGFloat(i) / CGFloat(count)
            return CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
        }
        if let down = event(.leftMouseDown, path[0]) { editor.mouseDown(with: down) }
        for p in path.dropFirst() { if let e = event(.leftMouseDragged, p) { editor.mouseDragged(with: e) } }
        if let up = event(.leftMouseUp, path.last!) { editor.mouseUp(with: up) }
    }

    /// Paths with a selected node, or every path when nothing is selected.
    var targetPaths: [Int] {
        let selected = Set(session.selection.map(\.path))
        guard let layer = session.currentLayer else { return [] }
        return selected.isEmpty ? Array(layer.paths.indices) : selected.sorted().filter(layer.paths.indices.contains)
    }

    private func editPaths(_ body: (inout OutlinePath) -> Void) {
        let targets = targetPaths
        session.mutateCurrentLayer { layer in
            for i in targets { body(&layer.paths[i]) }
        }
        session.selection.removeAll()
    }

    @objc func correctPathDirection(_ sender: Any?) {
        guard let previous = session.currentLayer else { return }
        var corrected = previous
        corrected.correctPathDirections()
        guard corrected.paths != previous.paths else { return }
        // Reverse traversal without moving a selected node to the other side.
        let selected = session.selection.compactMap { ref -> NodeRef? in
            guard corrected.paths.indices.contains(ref.path) else { return nil }
            let path = corrected.paths[ref.path]
            guard path.nodes.indices.contains(ref.node) else { return nil }
            guard path != previous.paths[ref.path] else { return ref }
            return NodeRef(path: ref.path, node: (path.nodes.count - ref.node) % path.nodes.count)
        }
        session.mutateCurrentLayer { $0.paths = corrected.paths }
        session.selection = Set(selected)
        editor.needsDisplay = true
    }

    @objc func reversePaths(_ sender: Any?) { editPaths { $0 = $0.reversed() } }
    @objc func addExtremes(_ sender: Any?) { editPaths { $0 = $0.addingExtremes() } }
    @objc func tidyUpPaths(_ sender: Any?) { editPaths { $0 = $0.tidied() } }

    /// Opens the selected corner nodes (on-curve nodes of closed paths).
    @objc func openCorners(_ sender: Any?) {
        guard let layer = session.currentLayer else { return }
        // Nodes by position: opening a corner renumbers the path's nodes.
        var corners: [Int: [CGPointLike]] = [:]
        for ref in session.selection where layer.paths.indices.contains(ref.path)
            && layer.paths[ref.path].nodes.indices.contains(ref.node)
            && layer.paths[ref.path].nodes[ref.node].type.isOnCurve {
            corners[ref.path, default: []].append(layer.paths[ref.path].nodes[ref.node].point)
        }
        guard !corners.isEmpty else { return showError("Selecione os nós de canto que devem ser abertos.") }
        var opened = 0
        session.mutateCurrentLayer { layer in
            for (i, points) in corners {
                for point in points {
                    guard let index = layer.paths[i].nodes.firstIndex(where: { $0.type.isOnCurve && $0.point == point }),
                          let path = layer.paths[i].openingCorner(at: index) else { continue }
                    layer.paths[i] = path
                    opened += 1
                }
            }
        }
        session.selection.removeAll()
        if opened == 0 { showError("Só cantos de paths fechados, entre retas ou curvas, podem ser abertos.") }
    }

    /// Caminho → Adicionar corner component…: a `_corner.*` glyph on each
    /// selected on-curve node, with the chosen alignment.
    @objc func addCornerComponentAction(_ sender: Any?) {
        guard let layer = session.currentLayer else { return }
        let corners = session.font.glyphs.map(\.name).filter { $0.hasPrefix("_corner.") }
        guard !corners.isEmpty else {
            return showError("A fonte não tem glifos de canto. Crie um glifo \"_corner.nome\" com um path aberto.")
        }
        let nodes = session.selection.filter { layer.paths.indices.contains($0.path)
            && layer.paths[$0.path].nodes.indices.contains($0.node) && layer.paths[$0.path].nodes[$0.node].type.isOnCurve }
        guard !nodes.isEmpty else { return showError("Selecione os nós onde o corner component deve entrar.") }
        let names = NSPopUpButton(frame: .zero, pullsDown: false)
        names.addItems(withTitles: corners)
        let alignment = NSPopUpButton(frame: .zero, pullsDown: false)
        alignment.addItems(withTitles: ["Pela saída", "Pela entrada", "No meio", "Sem alinhamento"])
        guard runForm(title: "Adicionar corner component",
                      message: "O primeiro path do glifo de canto substitui o nó, ajustado aos traços dos dois lados. "
                        + "Aparece na visão geral e no export.",
                      rows: [("Canto", names), ("Alinhamento", alignment)]) else { return }
        let name = corners[max(names.indexOfSelectedItem, 0)]
        let options = [0, 1, 2, 4][max(alignment.indexOfSelectedItem, 0)]
        session.mutateCurrentLayer { layer in
            for ref in nodes { layer.addCornerComponent(name, path: ref.path, node: ref.node, alignment: options) }
        }
    }

    /// Selected nodes that carry a corner component.
    private var selectedCornerNodes: [NodeRef] {
        guard let layer = session.currentLayer else { return [] }
        return session.selection.filter { layer.paths.indices.contains($0.path)
            && layer.paths[$0.path].nodes.indices.contains($0.node)
            && layer.cornerComponentScale(path: $0.path, node: $0.node) != nil }
    }

    /// Mirrors the selected corner components on one axis (negative scale).
    private func flipCorners(horizontally: Bool) {
        let nodes = selectedCornerNodes
        guard !nodes.isEmpty else { return showError("Selecione nós com corner component.") }
        session.mutateCurrentLayer { layer in
            for ref in nodes {
                guard let s = layer.cornerComponentScale(path: ref.path, node: ref.node) else { continue }
                layer.setCornerComponentScale(x: horizontally ? -s.x : s.x, y: horizontally ? s.y : -s.y, path: ref.path, node: ref.node)
            }
        }
        editor.needsDisplay = true
    }

    @objc func flipCornerHorizontallyAction(_ sender: Any?) { flipCorners(horizontally: true) }
    @objc func flipCornerVerticallyAction(_ sender: Any?) { flipCorners(horizontally: false) }

    /// Scale of the selected corner components, in percent (negative mirrors).
    @objc func cornerScaleAction(_ sender: Any?) {
        let nodes = selectedCornerNodes
        guard let first = nodes.first, let s = session.currentLayer?.cornerComponentScale(path: first.path, node: first.node) else {
            return showError("Selecione nós com corner component.")
        }
        let xField = NSTextField(string: GlyphsFile.number(s.x * 100)), yField = NSTextField(string: GlyphsFile.number(s.y * 100))
        for field in [xField, yField] { field.widthAnchor.constraint(equalToConstant: 80).isActive = true }
        guard runForm(title: "Escala do corner",
                      message: "Porcentagem em cada eixo; um valor negativo espelha o corner nesse eixo.",
                      rows: [("Horizontal (%)", xField), ("Vertical (%)", yField)]) else { return }
        guard let x = Double(xField.stringValue.replacingOccurrences(of: ",", with: ".")),
              let y = Double(yField.stringValue.replacingOccurrences(of: ",", with: ".")), x != 0, y != 0 else {
            return showError("Escala: dois números diferentes de 0.")
        }
        session.mutateCurrentLayer { layer in
            for ref in nodes { layer.setCornerComponentScale(x: x / 100, y: y / 100, path: ref.path, node: ref.node) }
        }
        editor.needsDisplay = true
    }

    /// Caminho → Remover corner components: from the selected nodes, or the whole layer.
    @objc func removeCornerComponentsAction(_ sender: Any?) {
        guard let layer = session.currentLayer, !layer.cornerComponents.isEmpty else { return }
        let targets = session.selection.isEmpty ? layer.cornerComponents.map { ($0.path, $0.node) }
                                                : session.selection.map { ($0.path, $0.node) }
        session.mutateCurrentLayer { $0.removeCornerComponents(at: targets) }
    }

    /// Caminho → Tornar primeiro nó: the selected on-curve node starts its (closed) path.
    @objc func makeNodeFirstAction(_ sender: Any?) {
        guard session.selection.count == 1, let ref = session.selection.first else {
            return showError("Selecione um único nó de um caminho fechado.")
        }
        var ok = false
        session.mutateCurrentLayer { ok = $0.makeNodeFirst(path: ref.path, node: ref.node) }
        guard ok, let count = session.currentLayer?.paths[ref.path].nodes.count else {
            return showError("Só um nó on-curve de um caminho fechado pode ser o primeiro.")
        }
        session.selection = [NodeRef(path: ref.path, node: count - 1)]
        editor.needsDisplay = true
    }

    @objc func closeOpenCorners(_ sender: Any?) { editPaths { $0 = $0.erasingOpenCorners() } }

    @objc func removeOverlap(_ sender: Any?) {
        guard #available(macOS 14, *) else { return showError("Operações booleanas exigem macOS 14 ou mais novo.") }
        session.mutateCurrentLayer { $0.removeOverlap() }
        session.selection.removeAll()
    }

    @objc func unionPaths(_ sender: Any?) { combine(.union) }
    @objc func subtractPaths(_ sender: Any?) { combine(.subtract) }
    @objc func intersectPaths(_ sender: Any?) { combine(.intersect) }

    /// In the palette a selected path can be a cutter for the remaining shapes.
    /// Keep open contours out of both operands, even with Select All.
    func combineFromPalette(_ operation: PathBoolean) {
        guard #available(macOS 14, *), let layer = session.currentLayer else { return }
        let closed = layer.paths.indices.filter { layer.paths[$0].closed }
        let selected = Set(session.selection.map(\.path))
        let targets = closed.filter { selected.contains($0) }
        let empty = selected.isEmpty && session.selectedComponents.isEmpty
            && session.selectedAnchors.isEmpty && session.selectedGuides.isEmpty
        guard !closed.isEmpty, empty || !targets.isEmpty else { NSSound.beep(); return }

        // Normalize each operand separately, preserving counters and leaving
        // paths outside the operation untouched (including their node order).
        func merged(_ indices: [Int]) -> [OutlinePath] {
            var group = Layer(layerId: layer.layerId)
            group.paths = indices.map { layer.paths[$0] }
            group.removeOverlap()
            return group.paths
        }
        let result: [OutlinePath]
        let used: Set<Int>
        switch operation {
        case .union:
            let paths = empty ? closed : targets
            used = Set(paths)
            result = merged(paths)
        case .subtract, .intersect:
            guard closed.count >= 2 else { NSSound.beep(); return }
            let cutters: [Int]
            if empty { cutters = Array(closed.suffix(1)) }
            else if targets.count == closed.count { cutters = Array(closed.dropFirst()) }
            else { cutters = targets }
            let others = Set(cutters)
            var group = Layer(layerId: layer.layerId)
            group.paths = merged(closed.filter { !others.contains($0) })
            let first = Array(group.paths.indices)
            group.paths += merged(cutters)
            group.combine(operation, first: first, others: Array(group.paths.indices.dropFirst(first.count)))
            used = Set(closed)
            result = group.paths
        }
        let untouched = layer.paths.indices.filter { !used.contains($0) }.map { layer.paths[$0] }
        session.mutateCurrentLayer { $0.paths = untouched + result }
        session.selection.removeAll()
    }

    /// The first selected path combined with the other selected ones.
    private func combine(_ operation: PathBoolean) {
        guard #available(macOS 14, *) else { return showError("Operações booleanas exigem macOS 14 ou mais novo.") }
        let targets = Array(Set(session.selection.map(\.path))).sorted()
        guard targets.count >= 2 else {
            return showError("Selecione nós em pelo menos dois paths: o primeiro é a base, os outros são combinados com ele.")
        }
        session.mutateCurrentLayer { $0.combine(operation, first: [targets[0]], others: Array(targets.dropFirst())) }
        session.selection.removeAll()
    }
}
