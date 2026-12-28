import AppKit
import TipusCore

extension MainWindowController {

    // MARK: - Filters

    /// Last values typed in each filter dialog, keyed by field.
    private static var filterValues: [String: String] = [
        "offset.x": "10", "offset.y": "10", "offset.position": "50",
        "round.radius": "20",
        "rough.length": "20", "rough.x": "5", "rough.y": "5", "rough.angle": "0",
        "hatch.originX": "0", "hatch.originY": "0", "hatch.step": "20", "hatch.angle": "45", "hatch.offset": "2",
    ]

    private func field(_ key: String) -> NSTextField {
        NSTextField(string: Self.filterValues[key] ?? "")
    }

    private func number(_ field: NSTextField, _ key: String) -> Double {
        Self.filterValues[key] = field.stringValue
        return Double(field.stringValue.replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    private func allGlyphsCheckbox() -> NSButton {
        NSButton(checkboxWithTitle: "Em todos os glifos do master atual", target: nil, action: nil)
    }

    // Replay the accepted parameters on the active layer. Never repeat a
    // previous whole-font operation silently on a different document.
    func repeatFilter() {
        guard let lastFilter, session.currentLayer != nil else { return NSSound.beep() }
        applyFilter(allGlyphs: false, lastFilter)
    }

    func applyFilter(allGlyphs: Bool, _ body: @escaping LayerFilter) {
        lastFilter = body
        if allGlyphs {
            let master = session.currentMasterID
            session.mutate { font in
                for g in font.glyphs.indices {
                    for l in font.glyphs[g].layers.indices where font.glyphs[g].layers[l].layerId == master {
                        body(&font.glyphs[g].layers[l], font.glyphs[g].name)
                    }
                }
            }
        } else {
            guard let name = session.currentGlyph?.name else { return }
            session.mutateCurrentLayer { body(&$0, name) }
        }
        session.selection.removeAll()
    }

    typealias LayerFilter = (inout Layer, String) -> Void

    /// Shows a filter's form with a live preview on the current layer; on OK the
    /// filter runs for real (one undoable change). `make` builds the filter from
    /// the fields as they are, or returns nil while they are invalid.
    private func runFilterForm(title: String, message: String, rows: [(String, NSView)], all: NSButton,
                               make: @escaping () -> LayerFilter?) {
        if session.editingBackground { all.isEnabled = false }
        let editingBackground = session.editingBackground
        let glyphIndex = session.currentGlyphIndex
        let layerIndex = session.currentLayerIndex
        let name = session.currentGlyph?.name ?? ""
        let preview = { [weak self] in
            guard let self, let li = layerIndex else { return }
            let filter = make()
            self.session.previewChange { font in
                guard let filter, font.glyphs.indices.contains(glyphIndex) else { return }
                if editingBackground {
                    var background = font.glyphs[glyphIndex].layers[li].backgroundLayer
                    filter(&background, name)
                    font.glyphs[glyphIndex].layers[li].setBackground(from: background)
                } else { filter(&font.glyphs[glyphIndex].layers[li], name) }
            }
        }
        let observer = FieldObserver(preview)
        for (_, view) in rows {
            if let field = view as? NSTextField, field.isEditable { field.delegate = observer }
            if let button = view as? NSButton, button !== all {
                button.target = observer
                button.action = #selector(FieldObserver.changed(_:))
            }
        }
        preview()
        let ok = runForm(title: title, message: message, rows: rows)
        session.endPreview()
        withExtendedLifetime(observer) {}
        guard ok else { return }
        guard let filter = make() else { return showError("Valores inválidos para \(title).") }
        lastFilterTitle = title
        applyFilter(allGlyphs: all.state == .on, filter)
    }

    @objc func shapeOrderFilter(_ sender: Any?) {
        let choice = NSPopUpButton()
        choice.addItems(withTitles: ["Contornos antes dos componentes", "Componentes antes dos contornos",
                                     "Contornos da esquerda para a direita", "Contornos de baixo para cima"])
        let all = allGlyphsCheckbox()
        if session.editingBackground { all.isEnabled = false }
        guard runForm(title: "Ordem das formas", message: "Camadas com hints vinculados são preservadas.",
                      rows: [("Ordem", choice), ("", all)]) else { return }
        let order = choice.indexOfSelectedItem
        lastFilterTitle = "Ordem das formas"
        applyFilter(allGlyphs: all.state == .on) { layer, _ in Self.orderShapes(&layer, by: order) }
    }

    static func orderShapes(_ layer: inout Layer, by order: Int) {
        guard (layer.extra["hints"]?.array ?? []).isEmpty else { return }
        if order < 2 {
            let p = String(repeating: "P", count: layer.paths.count)
            let c = String(repeating: "C", count: layer.components.count)
            layer.shapeOrder = order == 0 ? p + c : c + p
        } else {
            layer.paths = layer.paths.map { path in
                (path, path.nodes.map { order == 2 ? $0.x : $0.y }.min() ?? 0)
            }.sorted { $0.1 < $1.1 }.map(\.0)
        }
    }

    @objc func extrudeFilter(_ sender: Any?) {
        let x = NSTextField(string: Self.filterValues["extrude.x"] ?? "40")
        let y = NSTextField(string: Self.filterValues["extrude.y"] ?? "-40")
        let all = allGlyphsCheckbox()
        runFilterForm(title: "Extrudar", message: "Acrescenta faces vetoriais entre o desenho e seu deslocamento. Os contornos originais permanecem editáveis.",
                      rows: [("Deslocamento X", x), ("Deslocamento Y", y), ("", all)], all: all) { [unowned self] in
            let dx = number(x, "extrude.x"), dy = number(y, "extrude.y")
            guard abs(dx) <= 100000, abs(dy) <= 100000, dx != 0 || dy != 0 else { return nil }
            return { layer, _ in Self.extrude(&layer, dx: dx, dy: dy) }
        }
    }

    static func extrude(_ layer: inout Layer, dx: Double, dy: Double) {
        var faces = [OutlinePath]()
        for path in layer.paths {
            guard let start = path.nodes.firstIndex(where: { $0.type.isOnCurve }) else { continue }
            var points = Array(path.nodes[start...] + path.nodes[..<start])
            if path.closed { points.append(points[0]) }
            var a = points[0]
            var handles = [Node]()
            for b in points.dropFirst() {
                if !b.type.isOnCurve { handles.append(b); continue }
                defer { handles.removeAll(keepingCapacity: true); a = b }
                let cross = (b.x - a.x) * dy - (b.y - a.y) * dx
                if handles.isEmpty && abs(cross) < 1e-8 { continue }
                var nodes = [Node(x: a.x, y: a.y, type: .line)]
                nodes += handles.map { Node(x: $0.x, y: $0.y, type: .offcurve) }
                nodes.append(Node(x: b.x, y: b.y, type: b.type))
                nodes.append(Node(x: b.x + dx, y: b.y + dy, type: .line))
                nodes += handles.reversed().map { Node(x: $0.x + dx, y: $0.y + dy, type: .offcurve) }
                nodes.append(Node(x: a.x + dx, y: a.y + dy, type: b.type))
                let face = OutlinePath(closed: true, nodes: nodes)
                faces.append(cross > 0 ? face.reversed() : face)
            }
        }
        if let order = layer.validShapeOrder { layer.shapeOrder = order + String(repeating: "P", count: faces.count) }
        layer.paths += faces
    }

    @objc func offsetCurveFilter(_ sender: Any?) {
        let x = field("offset.x"), y = field("offset.y"), position = field("offset.position")
        let stroke = NSButton(checkboxWithTitle: "Fazer traço (Make Stroke)", target: nil, action: nil)
        let all = allGlyphsCheckbox()
        runFilterForm(title: "Expandir vetores",
                      message: "Afasta os contornos (valores negativos encolhem). Com traço, o path vira uma linha "
                        + "de 2× a distância; a posição é a parte do traço do lado de fora (50% centraliza).",
                      rows: [("Horizontal", x), ("Vertical", y), ("", stroke), ("Posição (%)", position), ("", all)],
                      all: all) { [unowned self] in
            let (dx, dy, p) = (number(x, "offset.x"), number(y, "offset.y"), number(position, "offset.position") / 100)
            let makeStroke = stroke.state == .on
            return { layer, _ in layer.offsetCurve(x: dx, y: dy, makeStroke: makeStroke, position: min(max(p, 0), 1)) }
        }
    }

    @objc func makeLinesFilter(_ sender: Any?) {
        let step = NSTextField(string: Self.filterValues["lines.length"] ?? "25")
        let all = allGlyphsCheckbox()
        runFilterForm(title: "Criar linhas", message: "Aproximar os contornos com segmentos retos de comprimento semelhante.",
                      rows: [("Comprimento", step), ("", all)], all: all) { [unowned self] in
            let length = number(step, "lines.length")
            guard (1...100000).contains(length) else { return nil }
            return { layer, _ in Self.makeLines(&layer, length: length) }
        }
    }

    static func makeLines(_ layer: inout Layer, length: Double) {
        guard (1...100000).contains(length), (layer.extra["hints"]?.array ?? []).isEmpty else { return }
        var lengthLimit = length * 50000
        for path in layer.paths {
            guard let first = path.nodes.first else { continue }
            var previous = first
            for node in path.nodes.dropFirst() {
                lengthLimit -= hypot(node.x - previous.x, node.y - previous.y)
                previous = node
            }
            if path.closed { lengthLimit -= hypot(first.x - previous.x, first.y - previous.y) }
        }
        guard lengthLimit >= 0 else { return }
        layer.roughen(segmentLength: length, horizontal: 0, vertical: 0)
    }

    @objc func roundedFontFilter(_ sender: Any?) {
        let width = NSTextField(string: Self.filterValues["rounded.width"] ?? "60")
        let all = allGlyphsCheckbox()
        runFilterForm(title: "Fonte arredondada",
                      message: "Transformar linhas abertas em traços com pontas e junções arredondadas. Contornos fechados e camadas com hints permanecem intactos.",
                      rows: [("Espessura", width), ("", all)], all: all) { [unowned self] in
            let value = number(width, "rounded.width")
            guard (0.1...10000).contains(value) else { return nil }
            return { layer, _ in Self.roundedStrokes(&layer, width: value) }
        }
    }

    static func roundedStrokes(_ layer: inout Layer, width: Double) {
        guard (0.1...10000).contains(width), (layer.extra["hints"]?.array ?? []).isEmpty else { return }
        layer.paths = layer.paths.flatMap { path -> [OutlinePath] in
            guard !path.closed, path.nodes.count > 1, let line = GlyphPathBuilder.path(for: path) else { return [path] }
            let stroke = line.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 4)
            var outlines = Layer.outlines(from: stroke)
            guard !outlines.isEmpty else { return [path] }
            outlines[0].extra = path.extra
            return outlines
        }
    }

    @objc func roundCornersFilter(_ sender: Any?) {
        let radius = field("round.radius")
        let all = allGlyphsCheckbox()
        runFilterForm(title: "Arredondar cantos",
                      message: "Troca cada canto por um arco que toca os lados a esta distância do canto "
                        + "(no máximo metade do lado).",
                      rows: [("Raio", radius), ("", all)], all: all) { [unowned self] in
            let r = number(radius, "round.radius")
            return { layer, _ in layer.roundCorners(radius: r) }
        }
    }

    @objc func roughenFilter(_ sender: Any?) {
        let length = field("rough.length"), x = field("rough.x"), y = field("rough.y"), angle = field("rough.angle")
        let all = allGlyphsCheckbox()
        // One seed per dialog, so the preview and the result match.
        let seed = UInt64.random(in: 1...UInt64.max)
        runFilterForm(title: "Roughenizer",
                      message: "Redesenha os paths em retas curtas com os nós deslocados ao acaso.",
                      rows: [("Comprimento", length), ("Horizontal", x), ("Vertical", y), ("Ângulo", angle), ("", all)],
                      all: all) { [unowned self] in
            let (l, h, v, a) = (number(length, "rough.length"), number(x, "rough.x"), number(y, "rough.y"),
                                number(angle, "rough.angle"))
            return { layer, name in
                layer.roughen(segmentLength: max(l, 1), horizontal: h, vertical: v, angle: a,
                              seed: seed ^ UInt64(truncatingIfNeeded: name.hashValue))
            }
        }
    }

    @objc func hatchOutlineFilter(_ sender: Any?) {
        let ox = field("hatch.originX"), oy = field("hatch.originY"), step = field("hatch.step")
        let angle = field("hatch.angle"), offset = field("hatch.offset")
        let all = allGlyphsCheckbox()
        runFilterForm(title: "Hachurar",
                      message: "Troca o preenchimento por linhas paralelas. Com offset, cada linha vira um traço fechado.",
                      rows: [("Origem x", ox), ("Origem y", oy), ("Distância", step), ("Ângulo", angle),
                             ("Offset", offset), ("", all)], all: all) { [unowned self] in
            let origin = CGPointLike(x: number(ox, "hatch.originX"), y: number(oy, "hatch.originY"))
            let (s, a, o) = (number(step, "hatch.step"), number(angle, "hatch.angle"), number(offset, "hatch.offset"))
            // Very small steps would make thousands of lines while typing.
            guard s >= 1 else { return nil }
            return { layer, _ in layer.hatchOutline(origin: origin, stepWidth: s, angle: a, offset: max(o, 0)) }
        }
    }
}

/// Calls back when a form field is edited or a checkbox toggled.
final class FieldObserver: NSObject, NSTextFieldDelegate {
    private let body: () -> Void
    init(_ body: @escaping () -> Void) { self.body = body }
    func controlTextDidChange(_ obj: Notification) { body() }
    @objc func changed(_ sender: Any?) { body() }
}
