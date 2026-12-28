import AppKit
import TipusCore

struct LayerReferences {
    private var hiddenMasters = Set<String>()
    private var shownLayers = Set<String>()
    var colors: [String: NSColor] = [:]

    func visible(_ id: String, in font: FontDocument) -> Bool {
        font.masters.contains { $0.id == id } ? !hiddenMasters.contains(id) : shownLayers.contains(id)
    }

    mutating func setVisible(_ visible: Bool, layer id: String, in font: FontDocument) {
        if font.masters.contains(where: { $0.id == id }) {
            if visible { hiddenMasters.remove(id) } else { hiddenMasters.insert(id) }
        } else {
            if visible { shownLayers.insert(id) } else { shownLayers.remove(id) }
        }
    }

    func color(for id: String) -> NSColor { colors[id] ?? .systemBlue }
}

extension Layer {
    var hasDrawing: Bool { !components.isEmpty || paths.contains { !$0.nodes.isEmpty } }
}

extension Glyph {
    /// An unfinished weight is normal while drawing. This only affects the
    /// live overlay. Validation and export still check every source.
    var drawnLayersForComparison: Glyph {
        var copy = self
        copy.layers.removeAll { !$0.hasDrawing }
        return copy
    }
}

struct LayerEditError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension FontSession {
    /// Add a weight or edit its name and design location. Check everything
    /// before recording an undo step, including the axis added for a new font.
    @discardableResult
    func configureMaster(id: String, duplicate: Bool, name: String, coordinates: [Double]) throws -> String {
        try font.checkWritable()
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = font.masters.firstIndex(where: { $0.id == id }), !label.isEmpty else {
            throw LayerEditError("Informe um nome para a mestra.")
        }
        var draft = font
        if draft.axes.isEmpty { draft.addAxis(Axis(name: "Weight", tag: "wght"), value: 400) }
        guard coordinates.count == draft.axes.count, coordinates.allSatisfy(\.isFinite) else {
            throw LayerEditError("Informe uma posição numérica em cada eixo.")
        }
        let others = draft.masters.filter { duplicate || $0.id != id }
        guard !others.contains(where: { $0.name == label }) else {
            throw LayerEditError("Já existe uma mestra com esse nome.")
        }
        guard !others.contains(where: { $0.axesValues == coordinates }) else {
            throw LayerEditError("Essa posição já está em uso. Escolha uma coordenada diferente para a mestra.")
        }
        if duplicate || coordinates != draft.masters[index].axesValues {
            guard !draft.glyphs.contains(where: { glyph in
                glyph.layers.contains { !$0.isMasterLayer && draft.braceLocation(of: $0) == coordinates }
            }) else { throw LayerEditError("Já existe uma camada intermediária nessa posição.") }
        }
        var master = draft.masters[index]
        master.name = label
        // Evaluate the old mapping before replacing or adding its control point.
        if coordinates != master.axesValues, var parameters = master.extra["customParameters"]?.array {
            for i in parameters.indices {
                guard var param = parameters[i].dict, param["name"]?.text == "Axis Location",
                      param["disabled"]?.text != "1", var entries = param["value"]?.array else { continue }
                for j in entries.indices {
                    guard var entry = entries[j].dict,
                          let axis = draft.axes.firstIndex(where: { $0.name == entry["Axis"]?.text }),
                          coordinates.indices.contains(axis),
                          !master.axesValues.indices.contains(axis) || coordinates[axis] != master.axesValues[axis] else { continue }
                    let value = draft.userLocation(axis: axis, design: coordinates[axis])
                    entry["Location"] = .number(String(value))
                    entries[j] = .dict(entry)
                }
                param["value"] = .array(entries)
                parameters[i] = .dict(param)
            }
            master.extra["customParameters"] = .array(parameters)
        }
        master.axesValues = coordinates
        if duplicate {
            master.id = UUID().uuidString
            draft.masters.append(master)
            for i in draft.glyphs.indices {
                let layers = draft.glyphs[i].layers
                var next = layers.first { $0.layerId == id } ?? Layer(layerId: master.id)
                next.layerId = master.id
                next.associatedMasterId = nil
                next.name = nil
                draft.glyphs[i].layers.append(next)
            }
            draft.kerning[master.id] = draft.kerning[id]
            for key in ["kerningRTL", "kerningVertical"] {
                if var pairs = draft.extra[key]?.dict, let value = pairs[id] {
                    pairs[master.id] = value
                    draft.extra[key] = .dict(pairs)
                }
            }
        } else {
            draft.masters[index] = master
        }
        if draft != font { mutate { $0 = draft } }
        if duplicate {
            layerReferences.setVisible(true, layer: id, in: font)
            selectMaster(id: master.id)
        }
        return master.id
    }

    func reinterpolate(_ id: String, metricsOnly: Bool) throws {
        try font.checkWritable()
        guard let glyph = currentGlyph, let l = glyph.layers.firstIndex(where: { $0.layerId == id }) else { return }
        let result = try font.reinterpolatedLayer(of: glyph, layerID: id, metricsOnly: metricsOnly)
        guard result != glyph.layers[l] else { return }
        if currentForegroundLayer?.layerId == id && !metricsOnly {
            selection.removeAll()
            selectedAnchors.removeAll()
            selectedComponents.removeAll()
        }
        let g = currentGlyphIndex
        mutate { $0.glyphs[g].layers[l] = result }
    }

    @discardableResult
    func backupLayer(_ id: String) -> String? {
        guard let glyph = currentGlyph, var layer = glyph.layers.first(where: { $0.layerId == id }) else { return nil }
        let label = font.displayName(of: layer)
        layer.associatedMasterId = layer.associatedMasterId ?? id
        layer.layerId = UUID().uuidString
        layer.name = "Cópia de " + label
        var attrs = layer.extra["attr"]?.dict ?? [:]
        for key in ["coordinates", "axisRules", "color", "colorPalette"] { attrs[key] = nil }
        layer.extra["attr"] = attrs.isEmpty ? nil : .dict(attrs)
        let index = currentGlyphIndex
        mutate { $0.glyphs[index].layers.append(layer) }
        selectLayer(id: layer.layerId)
        return layer.layerId
    }

    /// Restore a backup without losing the old master drawing.
    func useBackup(_ id: String) {
        guard let glyph = currentGlyph, let b = glyph.layers.firstIndex(where: { $0.layerId == id }),
              let parent = glyph.layers[b].associatedMasterId,
              let m = glyph.layers.firstIndex(where: { $0.layerId == parent }) else { return }
        var master = glyph.layers[m], backup = glyph.layers[b]
        swap(&master.layerId, &backup.layerId)
        swap(&master.associatedMasterId, &backup.associatedMasterId)
        swap(&master.name, &backup.name)
        let index = currentGlyphIndex
        mutate { doc in
            doc.glyphs[index].layers[m] = backup
            doc.glyphs[index].layers[b] = master
        }
        selectMaster(id: parent)
    }

    func addPaletteLayer(masterID: String, palette: Int) throws {
        try font.checkWritable()
        guard let glyph = currentGlyph, let source = glyph.layers.first(where: { $0.layerId == masterID }),
              !glyph.layers.contains(where: { $0.associatedMasterId == masterID && $0.isPaintLayer }) else {
            throw LayerEditError("Escolha uma mestra sem camadas de preenchimento de cor.")
        }
        guard palette == 0xFFFF || font.colorPalettes.first?.indices.contains(palette) == true else {
            throw LayerEditError("Escolha uma cor da paleta da fonte.")
        }
        var layer = Layer(layerId: UUID().uuidString, width: source.width)
        layer.associatedMasterId = masterID
        let label = palette == 0xFFFF ? "*" : String(palette)
        layer.name = "Color " + label
        layer.paths = source.paths
        layer.components = source.components
        layer.shapeOrder = source.validShapeOrder
        if font.sourceFormatVersion >= 3 {
            layer.extra["attr"] = .dict(["colorPalette": palette == 0xFFFF ? .string("*") : .number(label)])
        }
        let index = currentGlyphIndex
        mutate { $0.glyphs[index].layers.append(layer) }
        selectLayer(id: layer.layerId)
    }
}

extension MainWindowController {
    func selectPaletteLayer(_ id: String) {
        if session.font.masters.contains(where: { $0.id == id }) { session.selectMaster(id: id) }
        else { session.selectLayer(id: id) }
    }

    func toggleReference(_ id: String) {
        let visible = session.layerReferences.visible(id, in: session.font)
        session.layerReferences.setVisible(!visible, layer: id, in: session.font)
        inspector.updateLayerSelection()
        editor.needsDisplay = true
    }

    func addMaster() { masterForm(session.currentMasterID, duplicate: true) }

    func masterForm(_ id: String, duplicate: Bool) {
        let font = session.font
        guard let base = font.masters.first(where: { $0.id == id }) else { return }
        let axes = font.axes.isEmpty ? [Axis(name: "Weight", tag: "wght")] : font.axes
        var values = axes.indices.map { base.axesValues.indices.contains($0) ? base.axesValues[$0] : (axes[$0].tag == "wght" ? 400 : 0) }
        var label = base.name
        if duplicate {
            let weight = axes.firstIndex { $0.tag == "wght" }
            let axis = weight ?? 0
            label = base.name + " cópia"
            if weight != nil, values[axis] == 400,
               !font.masters.contains(where: { $0.name == "Bold" || $0.axesValues[safeAxis: axis] == 700 }) {
                label = "Bold"
                values[axis] = 700
            } else {
                values[axis] = (font.masters.compactMap { $0.axesValues[safeAxis: axis] }.max() ?? values[axis]) + 100
            }
        }
        let name = NSTextField(string: label)
        let fields = values.map { NSTextField(string: GlyphsFile.number($0)) }
        var rows: [(String, NSView)] = [("Nome da mestra", name)]
        for (axis, field) in zip(axes, fields) { rows.append(("\(axis.name) (\(axis.tag))", field)) }
        let message = duplicate
            ? "Copia os desenhos e o kerning de \(base.name) para uma nova mestra. Ajuste os contornos para desenhar o novo peso."
            : "A alteração vale para todos os glifos da fonte."
        guard runForm(title: duplicate ? "Nova mestra" : "Editar mestra", message: message, rows: rows) else { return }
        let location = fields.compactMap { Double($0.stringValue.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) }
        do { try session.configureMaster(id: id, duplicate: duplicate, name: name.stringValue, coordinates: location) }
        catch { showError(error.localizedDescription) }
    }

    func editLayerName(_ id: String) {
        if session.font.masters.contains(where: { $0.id == id }) { return masterForm(id, duplicate: false) }
        guard let glyph = session.currentGlyph, let index = glyph.layers.firstIndex(where: { $0.layerId == id }) else { return }
        let layer = glyph.layers[index]
        if session.font.braceLocation(of: layer) != nil || session.font.bracketRules(of: layer) != nil ||
            layer.colorPaletteIndex(formatVersion: session.font.sourceFormatVersion) != nil {
            return showError("O nome dessa camada é definido pelas coordenadas, pela regra ou pela paleta de cor.")
        }
        let field = NSTextField(string: layer.name ?? "")
        guard runForm(title: "Renomear camada", message: "Camada de \(glyph.name)", rows: [("Nome", field)]) else { return }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty && value != glyph.layers[index].name else { return }
        let g = session.currentGlyphIndex
        session.mutate { $0.glyphs[g].layers[index].name = value }
    }

    func removeMaster() {
        if session.currentLayerID != nil { return deleteSpecialLayer(nil) }
        guard session.font.masters.count > 1,
              let master = session.font.masters.first(where: { $0.id == session.currentMasterID }) else {
            return showError("A fonte precisa ter pelo menos uma mestra.")
        }
        let alert = NSAlert()
        alert.messageText = "Remover \(master.name)?"
        alert.informativeText = "Isso remove as camadas e o kerning dessa mestra em toda a fonte."
        alert.addButton(withTitle: "Cancelar")
        alert.addButton(withTitle: "Remover")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        let id = master.id
        guard let next = session.font.masters.first(where: { $0.id != id }) else { return }
        session.selectMaster(id: next.id)
        session.mutate { font in
            font.masters.removeAll { $0.id == id }
            for i in font.glyphs.indices {
                font.glyphs[i].layers.removeAll { $0.layerId == id || $0.associatedMasterId == id }
            }
            font.kerning[id] = nil
            for key in ["kerningRTL", "kerningVertical"] {
                guard var data = font.extra[key]?.dict else { continue }
                data[id] = nil
                font.extra[key] = .dict(data)
            }
            for i in font.instances.indices {
                guard var weights = font.instances[i].extra["instanceInterpolations"]?.dict else { continue }
                weights[id] = nil
                font.instances[i].extra["instanceInterpolations"] = .dict(weights)
            }
        }
    }
}

private extension Array where Element == Double {
    subscript(safeAxis index: Int) -> Double? { indices.contains(index) ? self[index] : nil }
}
