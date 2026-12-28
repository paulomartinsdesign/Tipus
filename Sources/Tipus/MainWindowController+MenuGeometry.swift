import AppKit
import TipusCore

extension MainWindowController {
    private func values(_ title: String, _ message: String, _ rows: [(String, Double)]) -> [Double]? {
        let fields = rows.map { NSTextField(string: formatNumber($0.1)) }
        guard runForm(title: title, message: message, rows: zip(rows, fields).map { ($0.0, $1) }) else { return nil }
        let values = fields.compactMap { Double($0.stringValue.replacingOccurrences(of: ",", with: ".")) }
        guard values.count == rows.count, values.allSatisfy({ $0.isFinite && abs($0) <= 100000 }) else {
            showError("Informe valores numéricos entre −100000 e 100000.")
            return nil
        }
        return values
    }

    // The selected ends determine the join, independent of zoom and hit radius.
    func reconnectedLayer() -> Layer? {
        guard session.selection.count == 2, var layer = session.currentLayer,
              (layer.extra["hints"]?.array ?? []).isEmpty else { return nil }
        let pair = session.selection.sorted { ($0.path, $0.node) < ($1.path, $1.node) }
        for ref in pair {
            guard layer.paths.indices.contains(ref.path) else { return nil }
            let path = layer.paths[ref.path]
            guard !path.closed, path.nodes.count > 1, ref.node == 0 || ref.node == path.nodes.count - 1,
                  path.nodes[ref.node].type.isOnCurve else { return nil }
        }
        let a = pair[0], b = pair[1]
        var first = layer.paths[a.path]
        if a.path == b.path {
            guard first.nodes.count >= 3 else { return nil }
            if first.nodes[0].point == first.nodes.last?.point {
                guard first.nodes.count > 3, first.nodes.last?.extra == nil || first.nodes.last?.extra == first.nodes[0].extra else { return nil }
                let end = first.nodes.removeLast()
                first.nodes[0].type = end.type
            } else { first.nodes[0].type = .line }
            first.closed = true
        } else {
            if a.node == 0 { first = first.reversed() }
            var second = layer.paths[b.path]
            if b.node != 0 { second = second.reversed() }
            guard second.extra.isEmpty || first.extra == second.extra else { return nil }
            if first.nodes.last?.point == second.nodes[0].point {
                guard second.nodes[0].extra == nil || second.nodes[0].extra == first.nodes.last?.extra else { return nil }
                second.nodes.removeFirst()
            } else { second.nodes[0].type = .line }
            first.nodes += second.nodes
            layer.removePaths([b.path])
        }
        layer.paths[a.path] = first
        return layer
    }

    @objc func reconnectNodes(_ sender: Any?) {
        guard let layer = reconnectedLayer() else { return }
        session.selection.removeAll()
        session.mutateCurrentLayer { $0 = layer }
    }

    // Collapse a chamfer or fillet into the intersection of its two flanking
    // straight segments. Keep the original start point when it survives.
    func sharpenedLayer() -> Layer? {
        guard session.selection.count == 2, var layer = session.currentLayer,
              (layer.extra["hints"]?.array ?? []).isEmpty else { return nil }
        let refs = session.selection.sorted { $0.node < $1.node }
        guard refs[0].path == refs[1].path, layer.paths.indices.contains(refs[0].path) else { return nil }
        let path = layer.paths[refs[0].path], count = path.nodes.count
        guard count >= 4, refs.allSatisfy({ path.nodes.indices.contains($0.node) && path.nodes[$0.node].type.isOnCurve }) else { return nil }
        for (first, last) in [(refs[0].node, refs[1].node), (refs[1].node, refs[0].node)] {
            if !path.closed && (first == 0 || last >= count - 1 || first > last) { continue }
            let indices = Array(path.nodes.indices[first...]) + Array(path.nodes.indices[..<first])
            let end = (last - first + count) % count
            let nodes = indices.map { path.nodes[$0] }
            guard end + 2 < count, nodes[0].type == .line, nodes[end + 1].type == .line,
                  nodes[count - 1].type.isOnCurve, nodes[1..<end].allSatisfy({ !$0.type.isOnCurve }),
                  nodes[1...end].allSatisfy({ $0.extra == nil }) else { continue }
            let p = nodes[count - 1], a = nodes[0], b = nodes[end], q = nodes[end + 1]
            let ux = a.x - p.x, uy = a.y - p.y, vx = b.x - q.x, vy = b.y - q.y
            let cross = ux * vy - uy * vx
            guard abs(cross) > 1e-8 else { continue }
            let t = ((b.x - a.x) * vy - (b.y - a.y) * vx) / cross
            let u = ((b.x - a.x) * uy - (b.y - a.y) * ux) / cross
            guard t >= 0, u >= 0, t * hypot(ux, uy) <= 10 * hypot(a.x - b.x, a.y - b.y) else { continue }
            var tip = a
            tip.x += t * ux
            tip.y += t * uy
            tip.smooth = false
            let removed = Set(indices[1...end])
            layer.paths[refs[0].path].nodes = path.nodes.indices.compactMap {
                removed.contains($0) ? nil : ($0 == first ? tip : path.nodes[$0])
            }
            return layer
        }
        return nil
    }

    @objc func sharpenCorner(_ sender: Any?) {
        guard let layer = sharpenedLayer() else { return }
        session.selection.removeAll()
        session.mutateCurrentLayer { $0 = layer }
    }

    @objc func transformOutlines(_ sender: Any?) {
        guard let v = values("Transformações", "Aplica à seleção ou a toda a camada, em torno da origem do inspetor.",
                             [("Escala horizontal (%)", 100), ("Escala vertical (%)", 100), ("Rotação (°)", 0),
                              ("Inclinação (°)", 0), ("Deslocamento X", 0), ("Deslocamento Y", 0)]) else { return }
        guard abs(v[3]) < 90, abs(v[0]) <= 10000, abs(v[1]) <= 10000 else {
            return showError("Use inclinação entre −90° e 90° e escalas de até 10000%.")
        }
        guard v != [100, 100, 0, 0, 0, 0] else { return }
        applyCustomTransform(scaleX: v[0], scaleY: v[1], rotation: v[2], skew: v[3], offsetX: v[4], offsetY: v[5])
    }

    @objc func transformMetrics(_ sender: Any?) {
        guard !session.editingBackground, let g = session.currentGlyphIndexIfValid, let l = session.currentLayerIndex,
              let v = values("Transformar métricas", "Somar unidades às margens da camada ativa.",
                             [("Esquerda", 0), ("Direita", 0)]), v != [0, 0] else { return }
        session.mutate { $0.adjustSidebearings(glyph: g, layer: l, left: v[0], right: v[1]) }
    }

    @objc func updateGlyphData(_ sender: Any?) {
        let selection = mode == .font ? overview.selectedGlyphs : [session.currentGlyphIndex]
        var font = session.font
        var assigned = Set(font.glyphs.flatMap(\.unicodes))
        for i in selection where font.glyphs.indices.contains(i) && font.glyphs[i].unicode == nil {
            guard let code = GlyphData.info(forName: font.glyphs[i].name).unicode,
                  Unicode.Scalar(code) != nil, assigned.insert(code).inserted else { continue }
            font.glyphs[i].unicodes = [code]
        }
        if font != session.font { session.mutate { $0 = font } }
    }

    @objc func setDefaultAnchors(_ sender: Any?) { placeAnchors(reset: false) }
    @objc func resetDefaultAnchors(_ sender: Any?) { placeAnchors(reset: true) }

    private func placeAnchors(reset: Bool) {
        guard let glyph = session.currentGlyph, let layer = session.currentLayer else { return }
        let bounds = session.font.outlineBounds(of: layer)
        let master = session.font.masters.first { $0.id == session.currentMasterID }
        let info = glyph.unicode.map(GlyphData.info(forUnicode:)) ?? GlyphData.info(forName: glyph.name)
        let height = info.subCategory == "Lowercase" ? master?.xHeight : master?.capHeight
        let x = bounds.map { (($0.minX + $0.maxX) / 2).rounded() } ?? (layer.width / 2).rounded()
        let top = bounds?.maxY ?? height ?? 700, bottom = bounds?.minY ?? 0
        let positions: [(String, Double)]
        if info.category == "Mark" {
            positions = (top + bottom) / 2 < 0 ? [("_bottom", top), ("bottom", bottom)] : [("_top", bottom), ("top", top)]
        } else {
            positions = [("top", top), ("bottom", bottom)]
        }
        var anchors = layer.anchors
        for (name, y) in positions {
            if let i = anchors.firstIndex(where: { $0.name == name }) {
                if reset { anchors[i].x = x; anchors[i].y = y.rounded() }
            } else {
                anchors.append(Anchor(name: name, x: x, y: y.rounded()))
            }
        }
        if layer.anchors != anchors { session.mutateCurrentLayer { $0.anchors = anchors } }
        editor.showAnchors = true
    }

    @objc func roundCoordinates(_ sender: Any?) {
        guard var result = session.currentLayer else { return }
        let all = session.selection.isEmpty && session.selectedAnchors.isEmpty && session.selectedComponents.isEmpty
            && session.selectedGuides.isEmpty
        for p in result.paths.indices {
            for n in result.paths[p].nodes.indices where all || session.selection.contains(NodeRef(path: p, node: n)) {
                result.paths[p].nodes[n].x.round()
                result.paths[p].nodes[n].y.round()
            }
        }
        for a in result.anchors.indices where all || session.selectedAnchors.contains(a) {
            result.anchors[a].x.round()
            result.anchors[a].y.round()
        }
        for c in result.components.indices where (all || session.selectedComponents.contains(c)) && result.components[c].transform.count == 6 {
            result.components[c].transform[4].round()
            result.components[c].transform[5].round()
        }
        for (i, guide) in result.guides.enumerated() where !guide.locked && (all || session.selectedGuides.contains(i)) {
            result.moveGuides([i], dx: guide.x.rounded() - guide.x, dy: guide.y.rounded() - guide.y)
        }
        if result != session.currentLayer { session.mutateCurrentLayer { $0 = result } }
    }

    @objc func setBackgroundFromLayer(_ sender: Any?) {
        guard !session.editingBackground, let glyph = session.currentGlyph, let current = session.currentLayerIndex else { return }
        let choices = NSPopUpButton()
        for (index, layer) in glyph.layers.enumerated() {
            let name = session.font.masters.first(where: { $0.id == layer.layerId })?.name ?? layer.name ?? layer.layerId
            choices.addItem(withTitle: "\(index + 1) · \(name)")
        }
        choices.selectItem(at: current)
        guard runForm(title: "Definir plano de fundo", message: "Copiar formas e âncoras para o fundo da camada ativa.",
                      rows: [("Origem", choices)]), glyph.layers.indices.contains(choices.indexOfSelectedItem) else { return }
        let source = glyph.layers[choices.indexOfSelectedItem]
        session.mutateCurrentLayer { $0.setBackground(from: source) }
        editor.showBackground = true
    }

    @objc func interpolateBackground(_ sender: Any?) {
        guard !session.editingBackground, let layer = session.currentLayer,
              let percent = values("Interpolar com plano de fundo", "0% mantém o desenho. 100% usa o plano de fundo.",
                                   [("Proporção (%)", 50)])?.first else { return }
        guard (0...100).contains(percent) else { return showError("Use uma porcentagem entre 0 e 100.") }
        guard let mixed = Self.blend(layer, amount: percent / 100) else {
            return showError("O plano de fundo precisa ter contornos, nós, componentes e âncoras compatíveis.")
        }
        if mixed != layer { session.mutateCurrentLayer { $0 = mixed } }
    }

    static func blend(_ layer: Layer, amount: Double) -> Layer? {
        guard let back = layer.background, !back.isEmpty, (0...1).contains(amount),
              layer.paths.count == back.paths.count, layer.components.map(\.ref) == back.components.map(\.ref),
              Set(layer.anchors.map(\.name)) == Set(back.anchors.map(\.name)),
              layer.anchors.count == back.anchors.count else { return nil }
        func mix(_ a: Double, _ b: Double) -> Double { a * (1 - amount) + b * amount }
        var result = layer
        for p in layer.paths.indices {
            let a = layer.paths[p], b = back.paths[p]
            guard a.closed == b.closed, a.nodes.map(\.type) == b.nodes.map(\.type) else { return nil }
            for n in a.nodes.indices {
                result.paths[p].nodes[n].x = mix(a.nodes[n].x, b.nodes[n].x)
                result.paths[p].nodes[n].y = mix(a.nodes[n].y, b.nodes[n].y)
            }
        }
        for c in layer.components.indices {
            let a = layer.components[c].transform, b = back.components[c].transform
            guard a.count == 6, b.count == 6 else { return nil }
            result.components[c].transform = zip(a, b).map { mix($0, $1) }
        }
        for i in layer.anchors.indices {
            let a = layer.anchors[i]
            guard let b = back.anchors.first(where: { $0.name == a.name }) else { return nil }
            result.anchors[i].x = mix(a.x, b.x)
            result.anchors[i].y = mix(a.y, b.y)
        }
        return result
    }
}
