import AppKit
import TipusCore

extension FontSession {
    /// Duplicate the master's drawing, never its background, metrics keys or
    /// hint program. All paths start with a solid fill. Components keep their
    /// own color definitions.
    func createColorLayer() throws {
        try font.checkWritable()
        guard !editingBackground, let index = currentGlyphIndexIfValid, let glyph = currentGlyph,
              let master = glyph.layers.first(where: { $0.layerId == currentMasterID }) else {
            throw FillError.noMaster
        }
        let related = glyph.layers.filter { ($0.associatedMasterId ?? $0.layerId) == currentMasterID }
        guard !related.contains(where: { $0.colorPaletteIndex(formatVersion: font.sourceFormatVersion) != nil })
        else { throw FillError.palette }
        var color = Layer(layerId: UUID().uuidString, width: master.width)
        color.associatedMasterId = currentMasterID
        let used = Set(related.compactMap(\.name))
        var number = 1
        while used.contains("Cor \(number)") { number += 1 }
        color.name = "Cor \(number)"
        color.extra["attr"] = .dict(["color": .number("1")])
        color.paths = master.paths
        color.components = master.components
        color.shapeOrder = master.validShapeOrder
        if !color.paths.isEmpty {
            color = try ColorFill().applying(to: color, paths: Set(color.paths.indices))
        }
        mutate { $0.glyphs[index].layers.append(color) }
        selectLayer(id: color.layerId)
    }

    func fillSelection() throws -> (layer: Layer, paths: Set<Int>) {
        try font.checkWritable()
        guard !editingBackground, let layer = currentLayer, layer.isPaintLayer else { throw FillError.noLayer }
        let selected = Set(selection.map(\.path))
        let paths = selected.isEmpty && selectedComponents.isEmpty ? Set(layer.paths.indices) : selected
        guard !paths.isEmpty, paths.isSubset(of: layer.paths.indices) else { throw FillError.noPaths }
        return (layer, paths)
    }

    func changeColorFill(_ fill: ColorFill) throws {
        let target = try fillSelection()
        let layer = try fill.applying(to: target.layer, paths: target.paths)
        guard target.layer != layer else { return }
        mutateCurrentLayer { $0 = layer }
    }
}

private enum FillError: LocalizedError {
    case noMaster, palette, noLayer, noPaths, coordinates
    var errorDescription: String? {
        switch self {
        case .noMaster: return "Selecione um glifo e saia da edição do fundo."
        case .palette: return "Este glifo já usa camadas de paleta. Escolha um glifo sem paleta para criar uma camada de cor."
        case .noLayer: return "Selecione uma camada de cor ou use Glifo → Nova camada de cor."
        case .noPaths: return "Selecione um contorno na camada de cor. Os componentes usam o preenchimento do glifo de origem."
        case .coordinates: return "Use números para as coordenadas e pontos distintos para o início e o fim do degradê linear."
        }
    }
}

final class ColorFillPreview: NSView {
    var sample: ((CGContext, CGRect) -> Bool)?

    override var intrinsicContentSize: NSSize { NSSize(width: 216, height: 100) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).addClip()
        for row in 0...Int(bounds.height / 8) {
            for col in 0...Int(bounds.width / 8) {
                ctx.setFillColor(CGColor(gray: (row + col).isMultiple(of: 2) ? 0.95 : 0.85, alpha: 1))
                ctx.fill(CGRect(x: col * 8, y: row * 8, width: 8, height: 8))
            }
        }
        if sample?(ctx, bounds.insetBy(dx: 7, dy: 7)) != true {
            ("Confira o preenchimento" as NSString).draw(at: CGPoint(x: 17, y: 42),
                withAttributes: [.foregroundColor: NSColor.black, .font: NSFont.systemFont(ofSize: 12)])
        }
    }
}

final class ColorFillEditor: NSObject, NSTextFieldDelegate {
    let preview = ColorFillPreview()
    let kind = NSPopUpButton()
    let stopMenu = NSPopUpButton()
    let insert = NSButton(title: "+", target: nil, action: nil)
    let remove = NSButton(title: "−", target: nil, action: nil)
    let well = NSColorWell()
    let alpha = NSSlider(value: 255, minValue: 0, maxValue: 255, target: nil, action: nil)
    let position = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    let opacityLabel = NSTextField(labelWithString: "")
    let offsetLabel = NSTextField(labelWithString: "")
    let coordinates = (0..<4).map { _ in NSTextField(string: "") }
    private var fill: ColorFill
    private var selected = 0

    init(_ initial: ColorFill) {
        fill = initial
        super.init()
        kind.addItems(withTitles: ["Cor sólida", "Degradê linear", "Degradê radial"])
        kind.selectItem(at: fill.kind.rawValue)
        kind.target = self
        kind.action = #selector(changeKind)
        for button in [insert, remove] {
            button.target = self
            button.action = #selector(editStops(_:))
            button.widthAnchor.constraint(equalToConstant: 30).isActive = true
        }
        insert.toolTip = "Adicionar parada de cor"
        remove.toolTip = "Excluir parada de cor"
        stopMenu.target = self
        stopMenu.action = #selector(selectStop)
        stopMenu.widthAnchor.constraint(equalToConstant: 136).isActive = true
        well.target = self
        well.action = #selector(updateColor)
        well.widthAnchor.constraint(equalToConstant: 60).isActive = true
        well.heightAnchor.constraint(equalToConstant: 26).isActive = true
        for slider in [alpha, position] {
            slider.widthAnchor.constraint(equalToConstant: 150).isActive = true
            slider.target = self
            slider.action = #selector(changeSlider)
        }
        for label in [opacityLabel, offsetLabel] { label.widthAnchor.constraint(equalToConstant: 55).isActive = true }
        for (field, value) in zip(coordinates, [initial.start.x, initial.start.y, initial.end.x, initial.end.y]) {
            field.delegate = self
            field.stringValue = String(value)
            field.widthAnchor.constraint(equalToConstant: 75).isActive = true
        }
        refresh()
    }

    func configurePreview(font: FontDocument, glyph: Glyph, master: String, layer: Layer, paths: Set<Int>) {
        let box = font.outlineBounds(of: layer)
        let left = box?.minX ?? 0, bottom = box?.minY ?? 0
        let width = max(1, (box?.maxX ?? layer.width) - left)
        let height = max(1, (box?.maxY ?? Double(font.unitsPerEm)) - bottom)
        preview.sample = { [weak self] ctx, rect in
            guard let self, let fill = try? self.result(),
                  let colored = try? fill.applying(to: layer, paths: paths) else { return false }
            let scale = min(rect.width / width, rect.height / height)
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -left - width / 2, y: -bottom - height / 2)
            return GlyphPathBuilder.drawPaints(for: glyph, layer: colored, font: font, masterID: master,
                                                in: ctx, fallback: CGColor(gray: 0, alpha: 1))
        }
        preview.needsDisplay = true
    }

    func controlTextDidChange(_ obj: Notification) { preview.needsDisplay = true }
    @objc private func updateColor() { preview.needsDisplay = true }

    private func storeColor() {
        guard let rgb = well.color.usingColorSpace(.sRGB) else { return }
        func channel(_ value: CGFloat) -> UInt8 { UInt8(max(0, min(255, (value * 255).rounded()))) }
        fill.stops[selected].color = PaletteColor(red: channel(rgb.redComponent), green: channel(rgb.greenComponent),
                                                   blue: channel(rgb.blueComponent), alpha: UInt8(alpha.doubleValue.rounded()))
    }

    private func refresh() {
        let gradient = fill.kind != .solid
        stopMenu.removeAllItems()
        for i in fill.stops.indices { stopMenu.addItem(withTitle: "Parada \(i + 1)") }
        stopMenu.selectItem(at: selected)
        stopMenu.isEnabled = gradient
        position.isEnabled = gradient
        insert.isEnabled = gradient && fill.stops.count < 65535
        remove.isEnabled = gradient && fill.stops.count > 2
        for (i, field) in coordinates.enumerated() {
            field.isEnabled = gradient && (i < 2 || fill.kind == .linear)
        }
        let stop = fill.stops[selected], c = stop.color
        well.color = NSColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255,
                             blue: CGFloat(c.blue) / 255, alpha: 1)
        alpha.doubleValue = Double(c.alpha)
        position.doubleValue = stop.offset
        updateLabels()
    }

    private func updateLabels() {
        preview.needsDisplay = true
        opacityLabel.stringValue = "\(Int((alpha.doubleValue * 100 / 255).rounded()))%"
        offsetLabel.stringValue = "\(GlyphsFile.number((position.doubleValue * 1000).rounded() / 10))%"
    }

    @objc private func changeKind() {
        storeColor()
        let next = ColorFill.Kind(rawValue: kind.indexOfSelectedItem) ?? .solid
        if fill.kind == .solid && next == .radial {
            coordinates[0].stringValue = "0.5"
            coordinates[1].stringValue = "0.5"
        }
        fill.kind = next
        if next == .solid { selected = 0 }
        refresh()
    }

    @objc private func changeSlider() {
        let low = selected == 0 ? 0 : fill.stops[selected - 1].offset
        let high = selected + 1 == fill.stops.count ? 1 : fill.stops[selected + 1].offset
        position.doubleValue = min(high, max(low, position.doubleValue))
        fill.stops[selected].offset = position.doubleValue
        updateLabels()
    }

    @objc private func selectStop() {
        storeColor()
        selected = stopMenu.indexOfSelectedItem
        refresh()
    }

    @objc private func editStops(_ sender: NSButton) {
        storeColor()
        if sender === insert {
            let left = min(selected, fill.stops.count - 2)
            let a = fill.stops[left], b = fill.stops[left + 1]
            func mid(_ x: UInt8, _ y: UInt8) -> UInt8 { UInt8((Int(x) + Int(y) + 1) / 2) }
            let c = PaletteColor(red: mid(a.color.red, b.color.red), green: mid(a.color.green, b.color.green),
                                 blue: mid(a.color.blue, b.color.blue), alpha: mid(a.color.alpha, b.color.alpha))
            selected = left + 1
            fill.stops.insert(.init((a.offset + b.offset) / 2, c), at: selected)
        } else if fill.stops.count > 2 {
            fill.stops.remove(at: selected)
            selected = min(selected, fill.stops.count - 1)
        }
        refresh()
    }

    func result() throws -> ColorFill {
        storeColor()
        if fill.kind == .solid { return fill }
        func point(_ i: Int) throws -> CGPointLike {
            let nums = coordinates[i...i+1].compactMap { Double($0.stringValue.replacingOccurrences(of: ",", with: ".")) }
            guard nums.count == 2, nums.allSatisfy(\.isFinite) else { throw FillError.coordinates }
            return CGPointLike(x: nums[0], y: nums[1])
        }
        fill.start = try point(0)
        if fill.kind == .linear {
            fill.end = try point(2)
            guard fill.start != fill.end else { throw FillError.coordinates }
        }
        return fill
    }

    var rows: [(String, NSView)] {
        func pair(_ n: Int) -> NSView {
            NSStackView(views: [NSTextField(labelWithString: "X"), coordinates[n],
                                NSTextField(labelWithString: "Y"), coordinates[n + 1]])
        }
        return [("Prévia", preview), ("Tipo", kind), ("Parada", NSStackView(views: [stopMenu, insert, remove])),
                ("Cor", well), ("Opacidade", NSStackView(views: [alpha, opacityLabel])),
                ("Posição", NSStackView(views: [position, offsetLabel])),
                ("Início ou centro", pair(0)), ("Fim", pair(2))]
    }
}

extension MainWindowController {
    @objc func addColorLayer(_ sender: Any?) {
        do {
            try session.createColorLayer()
            editor.showFill = true
        } catch { showError(error.localizedDescription) }
    }

    @objc func editColorFill(_ sender: Any?) {
        do {
            let target = try session.fillSelection()
            guard let index = target.paths.min(), let glyph = session.currentGlyph else { return }
            let first = target.layer.paths[index]
            let picker = ColorFillEditor(ColorFill(path: first) ?? ColorFill())
            picker.configurePreview(font: session.font, glyph: glyph, master: session.currentMasterID,
                                    layer: target.layer, paths: target.paths)
            defer { picker.well.deactivate() }
            let message = target.paths.count == 1 ? "O preenchimento será aplicado a um contorno."
                : "O preenchimento será aplicado a \(target.paths.count) contornos, usando o primeiro como referência."
            guard runForm(title: "Editar preenchimento", message: message + " As coordenadas são relativas aos limites do desenho, de 0 a 1.",
                          rows: picker.rows) else { return }
            try session.changeColorFill(picker.result())
            editor.showFill = true
        } catch { showError(error.localizedDescription) }
    }
}
