import AppKit
import TipusCore

extension MainWindowController {

    // MARK: - Interpolation

    /// Lists glyphs whose master, brace or bracket layers cannot interpolate.
    @objc func checkCompatibility(_ sender: Any?) {
        let font = session.font
        let issues = font.compatibilityIssues()
        let alert = NSAlert()
        if font.masters.count < 2 {
            alert.messageText = "A fonte tem um único master"
            alert.informativeText = "Não há o que interpolar."
        } else if issues.isEmpty {
            alert.messageText = "Todos os glifos são compatíveis"
            alert.informativeText = "\(font.glyphs.count) glifos, \(font.masters.count) masters: "
                + "mesmos contornos, nós, componentes e âncoras em todas as layers que interpolam."
        } else {
            let glyphs = Set(issues.map(\.glyph))
            alert.messageText = "\(glyphs.count) glifo\(glyphs.count == 1 ? "" : "s") incompatíve\(glyphs.count == 1 ? "l" : "is")"
            let shown = issues.prefix(40).map(\.description)
            alert.informativeText = shown.joined(separator: "\n")
                + (issues.count > shown.count ? "\n… e mais \(issues.count - shown.count)" : "")
        }
        alert.addButton(withTitle: "OK")
        if let window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    @objc func showFontInfoSheet(_ sender: Any?) {
        guard let window, window.attachedSheet == nil else { return }
        if let panel = fontInfoSheet?.window { return panel.makeKeyAndOrderFront(nil) }
        let original = session.font
        let sheet = FontInfoSheet(font: original, activeMaster: session.currentMasterID)
        sheet.onPreview = { [weak self] draft, id in
            self?.editor.metricPreviewMaster = id
            self?.editor.metricPreview = draft
        }
        sheet.onClose = { [weak self] in self?.fontInfoSheet = nil }
        sheet.onApply = { [weak self] edited in
            guard let self, edited != original, self.session.font == original else { return }
            let removed = !edited.masters.contains { $0.id == self.session.currentMasterID }
            if removed, let first = edited.masters.first {
                self.session.currentMasterID = first.id
                self.session.currentLayerID = nil
            }
            self.session.mutate { $0 = edited }
            if removed { self.session.selectMaster(id: self.session.currentMasterID) }
        }
        fontInfoSheet = sheet
        sheet.present(over: window)
    }

    // MARK: - Brace and bracket layers

    /// Asks for a location and adds a brace (intermediate) layer to the current
    /// glyph, copied from the current master's layer.
    @objc func addBraceLayer(_ sender: Any?) {
        let font = session.font
        guard let glyph = session.currentGlyph, !font.axes.isEmpty,
              let master = font.masters.first(where: { $0.id == session.currentMasterID }) else {
            showError("Layers intermediárias precisam de pelo menos um eixo (Arquivo → Dados da fonte).")
            return
        }
        let fields = font.axes.indices.map { i -> NSTextField in
            let field = NSTextField(string: master.axesValues.indices.contains(i)
                                    ? formatNumber(master.axesValues[i]) : "0")
            field.placeholderString = font.axes[i].name
            return field
        }
        guard runForm(title: "Nova layer intermediária",
                      message: "Posição da layer em \(glyph.name), uma por eixo. Ela interpola junto com os masters.",
                      rows: zip(font.axes, fields).map { ("\($0.name) (\($0.tag))", $1) }) else { return }
        let location = fields.map { Double($0.stringValue.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        let taken = font.sources(of: glyph).map(\.location)
        guard !taken.contains(location) else {
            showError("Já existe um master ou layer nessa posição.")
            return
        }
        var newID: String?
        session.mutate { newID = $0.addBraceLayer(glyph: glyph.name, masterID: master.id, coordinates: location) }
        if let newID { session.selectLayer(id: newID) }
    }

    /// Asks for an axis range and adds bracket (alternate) layers to the current
    /// glyph, one per master unless only the current one is wanted.
    @objc func addBracketLayer(_ sender: Any?) {
        let font = session.font
        guard let glyph = session.currentGlyph, !font.axes.isEmpty else {
            showError("Layers alternativas precisam de pelo menos um eixo (Arquivo → Dados da fonte).")
            return
        }
        let axisPopup = NSPopUpButton()
        axisPopup.addItems(withTitles: font.axes.map { "\($0.name) (\($0.tag))" })
        let minField = NSTextField(string: "")
        minField.placeholderString = "sem mínimo"
        let maxField = NSTextField(string: "")
        maxField.placeholderString = "sem máximo"
        let allMasters = NSButton(checkboxWithTitle: "Criar em todos os masters", target: nil, action: nil)
        allMasters.state = .on
        guard runForm(title: "Nova layer alternativa",
                      message: "\(glyph.name) troca de forma dentro da faixa: mínimo ≤ valor < máximo.",
                      rows: [("Eixo", axisPopup), ("Mínimo", minField), ("Máximo", maxField), ("", allMasters)])
        else { return }
        let parse = { (f: NSTextField) in Double(f.stringValue.replacingOccurrences(of: ",", with: ".")) }
        let rule = BracketRule(min: parse(minField), max: parse(maxField))
        guard rule.min != nil || rule.max != nil else {
            showError("Informe um mínimo ou um máximo.")
            return
        }
        var rules = Array(repeating: BracketRule(), count: font.axes.count)
        rules[max(0, axisPopup.indexOfSelectedItem)] = rule
        let masterIDs = allMasters.state == .on ? font.masters.map(\.id) : [session.currentMasterID]
        var newID: String?
        session.mutate { doc in
            for id in masterIDs {
                let added = doc.addBracketLayer(glyph: glyph.name, masterID: id, rules: rules)
                if id == self.session.currentMasterID { newID = added }
            }
        }
        if let newID { session.selectLayer(id: newID) }
    }

    /// Deletes the brace/bracket layer being edited and goes back to its master.
    @objc func deleteSpecialLayer(_ sender: Any?) {
        guard let id = session.currentLayerID, let index = session.currentGlyphIndexIfValid else {
            showError("Selecione uma camada intermediária, alternativa ou de cor no painel de camadas.")
            return
        }
        let master = session.currentMasterID
        session.mutate { $0.glyphs[index].layers.removeAll { $0.layerId == id } }
        session.selectMaster(id: master)
    }

    /// A modal alert with labeled controls; true when confirmed.
    func runForm(title: String, message: String, rows: [(String, NSView)]) -> Bool {
        let grid = NSGridView(views: rows.map { [NSTextField(labelWithString: $0.0), $0.1] })
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 6
        for (_, view) in rows where view is NSTextField {
            view.widthAnchor.constraint(equalToConstant: 160).isActive = true
        }
        grid.frame = NSRect(origin: .zero, size: grid.fittingSize)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.accessoryView = grid
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancelar")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func formatNumber(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }
}

extension MainWindowController {
    /// Fonte → Mapeamento de eixos…: the "Axis Mappings" parameter, one line of
    /// "user=design" pairs per axis. It starts from the map in use (from the
    /// parameter, "Axis Location" or the instances); left as it is, nothing changes.
    @objc func editAxisMappings(_ sender: Any?) {
        let font = session.font
        guard !font.axes.isEmpty else { return showError("A fonte não tem eixos.") }
        func text(_ pairs: [(user: Double, design: Double)]) -> String {
            pairs.map { "\(formatNumber($0.user))=\(formatNumber($0.design))" }.joined(separator: ", ")
        }
        var fields: [(String, NSTextField, String)] = []
        for (i, axis) in font.axes.enumerated() {
            let current = font.axisMappings(tag: axis.tag) ?? font.axisMap(i)?.points ?? []
            let field = NSTextField(string: text(current))
            field.placeholderString = "100=40, 400=80, 900=200"
            field.widthAnchor.constraint(equalToConstant: 280).isActive = true
            fields.append((axis.tag, field, field.stringValue))
        }
        guard runForm(title: "Mapeamento de eixos",
                      message: "Coordenada de usuário = coordenada de design, separados por vírgula (ex. 400=80). "
                        + "Vale para o DesignSpace e a fonte variável. Deixe vazio para tirar o eixo do mapeamento.",
                      rows: zip(font.axes, fields).map { axis, entry in ("\(axis.name) (\(axis.tag))", entry.1) })
        else { return }
        let hasParameter = font.axes.contains { font.axisMappings(tag: $0.tag) != nil }
        guard hasParameter || fields.contains(where: { $0.1.stringValue != $0.2 }) else { return }
        var mappings: [String: [(user: Double, design: Double)]] = [:]
        for (tag, field, _) in fields {
            guard let pairs = FontDocument.parseAxisPairs(field.stringValue) else {
                return showError("“\(field.stringValue)” não está no formato usuário=design.")
            }
            mappings[tag] = pairs
        }
        session.mutate { $0.setAxisMappings(mappings) }
    }
}

extension MainWindowController {
    /// Fonte → Origem da fonte variável…: the master at the default location.
    @objc func editVariableOrigin(_ sender: Any?) {
        let font = session.font
        guard font.masters.count > 1 else { return showError("Com um só master, ele é a origem.") }
        let menu = NSPopUpButton(frame: .zero, pullsDown: false)
        menu.addItem(withTitle: "Automática (\(font.withoutOrigin.originMaster?.name ?? "—"))")
        menu.addItems(withTitles: font.masters.map(\.name))
        let explicit = (font.extra["customParameters"]?.array ?? []).contains {
            ["Variable Font Origin", "Variation Font Origin"].contains($0.dict?["name"]?.text ?? "")
        }
        if explicit, let origin = font.originMaster, let i = font.masters.firstIndex(where: { $0.id == origin.id }) {
            menu.selectItem(at: i + 1)
        }
        guard runForm(title: "Origem da fonte variável",
                      message: "O master no ponto padrão dos eixos. Automática: o master cujo nome é o estilo comum a todos "
                        + "(ou Regular), senão o primeiro.",
                      rows: [("Master", menu)]) else { return }
        let index = menu.indexOfSelectedItem
        let id = index > 0 ? font.masters[index - 1].id : nil
        session.mutate { $0.setOriginMaster(id: id) }
    }
}

private extension FontDocument {
    /// The same font without an explicit origin (to show the automatic choice).
    var withoutOrigin: FontDocument {
        var copy = self
        copy.setOriginMaster(id: nil)
        return copy
    }
}
