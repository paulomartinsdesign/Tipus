import AppKit
import UniformTypeIdentifiers
import TipusCore

/// Master and style inspectors use the same source list, but edit different
/// parts of the draft. Rows are rebuilt only on selection/structure changes.
final class DesignList: NSView, NSTableViewDelegate, NSTableViewDataSource {
    private unowned let owner: FontInfoSheet
    private let isMaster: Bool
    private let list = NSTableView()
    private let sidebar = NSScrollView()
    private let details = NSScrollView()
    private let add = NSPopUpButton(frame: .zero, pullsDown: true)
    private let remove = NSButton(title: "−", target: nil, action: nil)
    private let count = NSTextField(labelWithString: "")
    // AppKit selects the first row synchronously when attaching the data
    // source. Wait until the owner completes its first explicit reload.
    private var reloading = true
    private var font: FontDocument { owner.font }
    var selectedRow: Int { list.selectedRow }

    init(owner: FontInfoSheet, isMaster: Bool) {
        self.owner = owner
        self.isMaster = isMaster
        super.init(frame: NSRect(x: 0, y: 0, width: 820, height: 490))
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("design"))
        col.width = 150
        list.addTableColumn(col)
        list.headerView = nil
        list.rowHeight = 42
        list.style = .plain
        list.selectionHighlightStyle = .regular
        list.intercellSpacing = .zero
        list.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        list.allowsEmptySelection = false
        list.delegate = self
        list.dataSource = self
        sidebar.hasVerticalScroller = true
        sidebar.documentView = list
        sidebar.borderType = .bezelBorder
        details.hasVerticalScroller = true
        details.drawsBackground = false
        count.font = .systemFont(ofSize: 11)
        count.textColor = .secondaryLabelColor
        add.addItems(withTitles: isMaster ? ["+", "Adicionar mestra", "Copiar selecionada", "Adicionar outra fonte…"]
            : ["+", "Adicionar instância", "Adicionar instância para cada mestra", "Instância como mestra", "Adicionar fonte variável"])
        add.toolTip = isMaster ? "Adicionar mestra" : "Adicionar estilo"
        remove.toolTip = isMaster ? "Remover mestra" : "Remover estilo"
        add.target = self
        add.action = #selector(create)
        remove.target = self
        remove.action = #selector(deleteRow)
        for item in [sidebar as NSView, details, add, remove, count] { addSubview(item) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        sidebar.frame = NSRect(x: 0, y: 34, width: 161, height: max(0, bounds.height - 34))
        details.frame = NSRect(x: 162, y: 0, width: max(0, bounds.width - 162), height: bounds.height)
        add.frame = NSRect(x: 0, y: 2, width: 40, height: 26)
        remove.frame = NSRect(x: 39, y: 2, width: 38, height: 26)
        count.frame = NSRect(x: 82, y: 6, width: 78, height: 17)
        if let form = details.documentView {
            form.setFrameSize(NSSize(width: details.contentSize.width, height: form.frame.height))
        }
    }

    func reload(at index: Int) {
        reloading = true
        list.reloadData()
        if list.numberOfRows > 0 {
            let row = min(max(0, index), list.numberOfRows - 1)
            list.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            list.scrollRowToVisible(row)
        }
        reloading = false
        refresh()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { isMaster ? font.masters.count : font.instances.count }

    private func name(_ row: Int) -> String {
        isMaster ? font.masters[row].name : font.instances[row].name
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTableCellView(frame: NSRect(x: 0, y: 0, width: 148, height: 42))
        let glyph = isMaster ? "circle.lefthalf.filled" : (font.instances[row].active ? "circle.fill" : "circle")
        let icon = NSImageView(image: NSImage(systemSymbolName: glyph, accessibilityDescription: nil)!)
        icon.frame = NSRect(x: 5, y: 9, width: 24, height: 24)
        icon.symbolConfiguration = .init(pointSize: 19, weight: .regular)
        let title = NSTextField(labelWithString: name(row))
        title.frame = NSRect(x: 36, y: 12, width: 105, height: 18)
        title.lineBreakMode = .byTruncatingTail
        title.autoresizingMask = [.width]
        cell.addSubview(icon)
        cell.addSubview(title)
        cell.textField = title
        cell.imageView = icon
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if !reloading { refresh() }
    }

    func refresh() {
        let row = selectedRow
        let n = numberOfRows(in: list)
        count.stringValue = "\(max(0, row + 1)) de \(n)"
        remove.isEnabled = row >= 0 && n > (isMaster ? 1 : 0)
        let form = DesignForm(width: max(540, details.contentSize.width))
        if row >= 0 && row < n {
            if isMaster { masterForm(form, row) } else { styleForm(form, row) }
        } else {
            form.heading(isMaster ? "Nenhuma mestra" : "Nenhum estilo")
            form.hint("Use o botão + à esquerda para adicionar.")
        }
        form.finish()
        details.documentView = form
        form.scroll(.zero)
        if isMaster { owner.preview() }
        needsLayout = true
    }

    private func rename(_ name: String, at row: Int) {
        if isMaster { owner.font.masters[row].name = name } else { owner.font.instances[row].name = name }
        let cell = list.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView
        cell?.textField?.stringValue = name
    }

    private func coordinates(_ form: DesignForm, _ row: Int) {
        guard !font.axes.isEmpty else { return }
        form.heading("Coordenadas dos eixos")
        let values = isMaster ? font.masters[row].axesValues : font.instances[row].axesValues
        for (i, axis) in font.axes.enumerated() {
            form.number(axis.name, id: "axis.\(i)", value: values.indices.contains(i) ? values[i] : 0) { [weak self] value in
                guard let self else { return }
                var updated = self.isMaster ? self.font.masters[row].axesValues : self.font.instances[row].axesValues
                while updated.count <= i { updated.append(0) }
                updated[i] = value
                if self.isMaster { self.owner.font.masters[row].axesValues = updated }
                else { self.owner.font.instances[row].axesValues = updated }
            }
        }
    }

    private func masterForm(_ form: DesignForm, _ row: Int) {
        let master = font.masters[row]
        form.heading("Geral")
        form.text("Nome da mestra", id: "master.name", value: master.name) { [weak self] in self?.rename($0, at: row) }
        form.text("Ícone", id: "master.icon", value: master.extra["iconName"]?.text ?? "", optional: true,
                  placeholder: "Automático") { [weak self] in
            self?.owner.font.masters[row].extra["iconName"] = $0.isEmpty ? nil : .string($0)
        }
        coordinates(form, row)
        form.heading("Métricas", plus: { [weak self] in self?.addDefinition(.metric) })
        form.columns()
        let titles = ["ascender": "Ascendente", "cap height": "Altura da maiúscula", "x-height": "Altura-x",
                      "baseline": "Linha de base", "descender": "Descendente"]
        for metric in font.designMetrics(of: master) {
            let slot = metric.slot
            let base = metric.name.isEmpty ? (titles[metric.type] ?? metric.type) : metric.name
            let title = metric.filtered ? "\(base) · filtrada" : base
            form.metric(title, row: metric, change: { [weak self] pos, over in
                guard let self else { return }
                self.owner.font.setDesignMetric(master: row, slot: slot, position: pos, overshoot: over)
                self.owner.preview()
            }, remove: { [weak self] in self?.removeDefinition(.metric, slot) })
        }
        form.number("Ângulo do itálico", id: "italic", value: font.italicAngle(ofMaster: row), limit: 89.9999) { [weak self] in
            self?.owner.font.setItalicAngle($0, master: row)
        }
        form.hint("Overshoot em unidades da fonte. Positivo acima da linha, negativo abaixo e zero sem faixa.")
        form.heading("Hastes")
        let stems = font.stems
        for (i, value) in font.stemValues(ofMaster: row).enumerated() {
            form.number(stems[i].name, id: "stem.\(i)", value: value) { [weak self] v in
                guard let self else { return }
                var values = self.font.stemValues(ofMaster: row)
                values[i] = v
                self.owner.font.setStemValues(values, master: row)
            }
        }
        form.action("Editar hastes…", target: owner, selector: #selector(FontInfoSheet.editMasterStems))
        form.heading("Parâmetros personalizados")
        form.action("Parâmetros da mestra…", target: owner, selector: #selector(FontInfoSheet.editMasterParameters))
        form.heading("Valores numéricos", plus: { [weak self] in self?.addDefinition(.number) })
        let values = master.extra["numberValues"]?.array ?? []
        for (slot, item) in (font.extra["numbers"]?.array ?? []).enumerated() {
            let value = values.indices.contains(slot) ? values[slot].text.flatMap(Double.init) : nil
            form.number(item.dict?["name"]?.text ?? "Valor", id: "number.\(slot)", value: value ?? 0,
                        remove: { [weak self] in self?.removeDefinition(.number, slot) }) { [weak self] in
                self?.owner.font.setNamedNumber($0, master: row, slot: slot)
            }
        }
    }

    private func styleForm(_ form: DesignForm, _ row: Int) {
        let style = font.instances[row]
        let variable = style.extra["type"]?.text == "variable"
        form.heading(variable ? "Fonte variável" : "Geral")
        form.toggle("Ativo", on: style.active) { [weak self] state in
            self?.owner.font.instances[row].active = state
            self?.list.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
        }
        form.text("Nome do estilo", id: "style.name", value: style.name) { [weak self] in self?.rename($0, at: row) }
        if !variable {
            for (key, title, placeholder, upper) in [("weightClass", "Classe de peso", "Automática · 1 a 1000", 1000),
                                                     ("widthClass", "Classe de largura", "Automática · 1 a 9", 9)] {
                form.text(title, id: key, value: style.extra[key]?.text ?? "", optional: true, placeholder: placeholder,
                          validate: { Int($0).map { (1...upper).contains($0) } == true }) { [weak self] in
                    self?.owner.font.instances[row].extra[key] = $0.isEmpty ? nil : .number($0)
                }
            }
            coordinates(form, row)
            form.heading("Conexão de estilos")
            for (key, title) in [("isBold", "Negrito"), ("isItalic", "Itálico")] {
                form.toggle(title, on: style.extra[key]?.text == "1") { [weak self] in
                    self?.owner.font.instances[row].extra[key] = $0 ? .number("1") : nil
                }
            }
            form.text("Vinculado a", id: "linkStyle", value: style.extra["linkStyle"]?.text ?? "",
                      optional: true, placeholder: "Regular") { [weak self] in
                self?.owner.font.instances[row].extra["linkStyle"] = $0.isEmpty ? nil : .string($0)
            }
        }
        form.heading("Propriedades")
        form.action("Traduções…", target: owner, selector: #selector(FontInfoSheet.editStyleTranslations))
        form.action("Parâmetros personalizados…", target: owner, selector: #selector(FontInfoSheet.editInstanceParameters))
    }

    private func addDefinition(_ kind: FontDocument.NamedValue) {
        guard let window, window.makeFirstResponder(nil) else { return }
        let name = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        name.placeholderString = kind == .metric ? "Altura da versalete" : "Nome do valor"
        let alert = NSAlert()
        alert.messageText = kind == .metric ? "Nova métrica" : "Novo valor numérico"
        alert.informativeText = "O nome é compartilhado. Cada mestra terá seu próprio valor."
        alert.accessoryView = name
        alert.addButton(withTitle: "Adicionar")
        alert.addButton(withTitle: "Cancelar")
        alert.window.initialFirstResponder = name
        alert.beginSheetModal(for: window) { [weak self] result in
            let label = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let self, result == .alertFirstButtonReturn, !label.isEmpty else { return }
            self.owner.font.addNamedValue(kind, name: label)
            self.refresh()
        }
    }

    private func removeDefinition(_ kind: FontDocument.NamedValue, _ slot: Int) {
        owner.font.removeNamedValue(kind, at: slot)
        refresh()
    }

    @objc private func create() {
        guard window?.makeFirstResponder(nil) != false else { return }
        let row = selectedRow
        if isMaster {
            switch add.indexOfSelectedItem {
            case 1: appendMaster(from: font, row: row, empty: true)
            case 2: appendMaster(from: font, row: row)
            case 3:
                guard let window else { return }
                let panel = NSOpenPanel()
                panel.allowedContentTypes = FontFile.readable.compactMap { UTType(filenameExtension: $0) }
                panel.beginSheetModal(for: window) { [weak self] result in
                    guard let self, result == .OK, let url = panel.url else { return }
                    do {
                        let source = try FontFile.read(url: url)
                        guard source.unitsPerEm == self.font.unitsPerEm,
                              source.axes.map(\.tag) == self.font.axes.map(\.tag),
                              source.extra["metrics"] == self.font.extra["metrics"],
                              source.stems == self.font.stems, source.extra["numbers"] == self.font.extra["numbers"] else {
                            return self.owner.message("Fontes incompatíveis", "Confira as unidades por em, eixos, métricas, hastes e valores numéricos das duas fontes.")
                        }
                        self.appendMaster(from: source, row: 0, label: source.masters.first?.name)
                    } catch { self.owner.message("Não foi possível importar", error.localizedDescription) }
                }
            default: break
            }
            return
        }
        switch add.indexOfSelectedItem {
        case 1:
            owner.font.instances.append(Instance(name: "Estilo \(font.instances.count + 1)", axesValues: font.originMaster?.axesValues ?? []))
        case 2:
            let all = font.masters.map { Instance(name: $0.name, axesValues: $0.axesValues) }
            owner.font.instances += all
        case 3:
            do {
                let source = try font.editableInstance(at: row)
                owner.masters.appendMaster(from: source, row: 0, label: font.instances[row].name)
                owner.selectTab(2)
            } catch { owner.message("Não foi possível criar a mestra", error.localizedDescription) }
            return
        case 4:
            var style = Instance(name: "Variable", axesValues: [])
            style.extra["type"] = .string("variable")
            owner.font.instances.append(style)
        default: return
        }
        reload(at: font.instances.count - 1)
    }

    /// Map by glyph name, never by the order in the imported file.
    func appendMaster(from source: FontDocument, row: Int, empty: Bool = false, label: String? = nil) {
        guard source.masters.indices.contains(row) else { return }
        var copy = source.masters[row]
        let old = copy.id
        copy.id = UUID().uuidString
        copy.name = label ?? (empty ? "Mestra \(font.masters.count + 1)" : copy.name + " cópia")
        if font.axes.isEmpty {
            owner.font.addAxis(Axis(name: "Weight", tag: "wght"), value: 400)
            copy.axesValues = [400]
        }
        while copy.axesValues.count < font.axes.count { copy.axesValues.append(0) }
        if font.masters.contains(where: { $0.axesValues == copy.axesValues }) {
            copy.axesValues[0] = (font.masters.compactMap { $0.axesValues.first }.max() ?? 0) + 100
        }
        owner.font.masters.append(copy)
        let glyphs = Dictionary(source.glyphs.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        for i in owner.font.glyphs.indices {
            let layer = glyphs[owner.font.glyphs[i].name]?.layer(for: old)
            var next = (!empty ? layer : nil) ?? Layer(layerId: copy.id, width: layer?.width ?? 600)
            next.layerId = copy.id
            next.associatedMasterId = nil
            owner.font.glyphs[i].layers.append(next)
        }
        if !empty { owner.font.kerning[copy.id] = source.kerning[old] }
        for key in ["kerningRTL", "kerningVertical"] {
            if !empty, let value = source.extra[key]?.dict?[old] {
                var data = owner.font.extra[key]?.dict ?? [:]
                data[copy.id] = value
                owner.font.extra[key] = .dict(data)
            }
        }
        owner.axesTable.reloadData()
        reload(at: font.masters.count - 1)
    }

    @objc private func deleteRow() {
        guard window?.makeFirstResponder(nil) != false, selectedRow >= 0 else { return }
        let row = selectedRow
        if isMaster {
            guard font.masters.count > 1, let window else { return }
            let alert = NSAlert()
            alert.messageText = "Remover \(name(row))?"
            alert.informativeText = "As camadas e os pares de kerning desta mestra serão removidos ao confirmar os dados da fonte."
            alert.addButton(withTitle: "Cancelar")
            alert.addButton(withTitle: "Remover")
            alert.beginSheetModal(for: window) { [weak self] result in
                guard let self, result == .alertSecondButtonReturn else { return }
                let id = self.owner.font.masters.remove(at: row).id
                for i in self.owner.font.glyphs.indices {
                    self.owner.font.glyphs[i].layers.removeAll { $0.layerId == id || $0.associatedMasterId == id }
                }
                self.owner.font.kerning[id] = nil
                for key in ["kerningRTL", "kerningVertical"] {
                    guard var data = self.font.extra[key]?.dict else { continue }
                    data[id] = nil
                    self.owner.font.extra[key] = .dict(data)
                }
                for i in self.owner.font.instances.indices {
                    guard var weights = self.font.instances[i].extra["instanceInterpolations"]?.dict else { continue }
                    weights[id] = nil
                    self.owner.font.instances[i].extra["instanceInterpolations"] = .dict(weights)
                }
                self.reload(at: row)
            }
        } else {
            owner.font.instances.remove(at: row)
            reload(at: row)
        }
    }
}
